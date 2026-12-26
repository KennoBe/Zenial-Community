-- Guild vault (issue #78): requests of guild members for items, taken over, approved and shipped by hand by officers. Data model, storage,
-- rules and encoding only. This file sends nothing and needs neither the profile (Z.db.visible), the lounge nor the ZENIAL network;
-- it needs a confirmed guild (GuildActivity.Confirmed) and no offline mode. Plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md.
--  * Kept per guild and character in ZenialCommunityDB.guildVault (at most 3 guilds). Unknown is never a right and never a reason to delete.
--  * A finished request (done, rejected, cancelled) is final: no received state opens it again. Shipments are united by their sid.
--  * Texts for players do not live here, only codes (states, operations, refusal codes).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local DAY=86400
local GV={QTY_MAX=10000,REASON_MAX=200,NAME_MAX=80,VAR_MAX=80,FB_MAX=120,CHECK_MAX=80,SHIPS_MAX=20,HIST_MAX=16,OPEN_MAX=5,RECS_MAX=300,
    TOMBS_MAX=1000,REPORTED_MAX=600,KEEP=30*DAY,TOMB_KEEP=90*DAY,GUILD_MAX=3,CHARS_MAX=40,LOSS_NEED=3,LOSS_GAP=5,LEAVE_WAIT=60,PRUNE_GAP=60,
    SLACK=DAY,ITEM_MAX=10000000,SID_MAX=32}
Z.GuildVault=GV
GV.rev=0
GV.listeners=GV.listeners or{}
GV.Encode,GV.Decode={},{}

local STATE_CODE={open="o",claimed="c",approved="a",partial="p",done="d",rejected="r",cancelled="x"}
local CODE_STATE={};for k,v in pairs(STATE_CODE)do CODE_STATE[v]=k end
local CLOSED={done=true,rejected=true,cancelled=true}
local HIST_OPS="ncarsxzkgt" -- n = created
local DYN_KEYS={"term","rev","no","state","coord","coordName","handler","handlerName","sent","fb","check","cancelAsked","upd","ships","hist"}

local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function esc(s)return(s:gsub("[%%|;,:=%c]",function(c)return string.format("%%%02X",c:byte())end))end
local function unesc(s)
    if type(s)~="string"or s:gsub("%%%x%x",""):find("%",1,true)then return nil end
    return(s:gsub("%%(%x%x)",function(h)return string.char(tonumber(h,16))end))
end
-- Number of characters of a UTF-8 text; nil when it is damaged.
local function charCount(s)
    local n,i,len=0,1,#s
    while i<=len do
        local c=s:byte(i)
        local extra=c<128 and 0 or c>=194 and c<=223 and 1 or c>=224 and c<=239 and 2 or c>=240 and c<=244 and 3 or nil
        if not extra then return nil end
        for j=1,extra do local b=s:byte(i+j);if not b or b<128 or b>191 then return nil end end
        i=i+1+extra;n=n+1
    end
    return n
end
local HEX,MOD="0123456789abcdef",4294967291
local function hash(text)
    local h=5381
    for i=1,#text,48 do
        local bytes={text:byte(i,math.min(i+47,#text))}
        for j=1,#bytes do h=(h*131+bytes[j])%MOD end
    end
    h=(h*131+#text)%MOD
    local out={}
    for i=8,1,-1 do local d=h%16;out[i]=HEX:sub(d+1,d+1);h=(h-d)/16 end
    return table.concat(out)
end
local function sumOK(s)return type(s)=="string"and s:match("^%x%x%x%x%x%x%x%x$")~=nil end
function GV.Sum(text)return hash(type(text)=="string"and text or"")end
-- Free text: UTF-8 characters min..max, no control characters, no "|"; with min>0 not only blanks.
local function freeText(s,max,min)
    if type(s)~="string"or#s>max*4 or s:find("[%z\1-\31\127|]")then return false end
    local n=charCount(s)
    return n~=nil and n>=min and n<=max and(min==0 or s:find("%S")~=nil)
end
local function ridOK(id)return type(id)=="string"and#id<=40 and id:match("^%x%x%x%x%x%x%x%x%-%d+%-%d+$")~=nil end
local function varOK(v)return type(v)=="string"and#v<=GV.VAR_MAX and v:match("^[%d:%-]*$")~=nil end
local function sidOK(v)return type(v)=="string"and#v<=GV.SID_MAX and v:match("^[%w%-]+$")~=nil end
local function identityOK(s)return type(s)=="string"and L.Text(s,113)and(L.Identity(s))==s end
-- Text that is made valid: control characters and "|" removed, blanks collapsed; nil when empty or too long.
function GV.CleanText(text,max)
    if type(text)~="string"or#text>(max or GV.REASON_MAX)*4 then return nil end
    text=text:gsub("[%z\1-\31\127]"," "):gsub("|","/"):gsub("%s+"," "):gsub("^ ",""):gsub(" $","")
    local n=charCount(text)
    if not n or n<1 or n>(max or GV.REASON_MAX)then return nil end
    return text
end

-- Own character, guild list, rights ---------------------------------------------------------------------------------------------
local function ownID()return L.Identity(Z.me and Z.me.target)end
function GV.OwnID()return ownID()end
local function inCombat()return A.Call(InCombatLockdown)==true end
-- The game blocks the guild functions in combat: there the last known guild stays.
local function guildInfo()
    if inCombat()then return GV.lastName,GV.lastKey end
    local G=Z.GuildActivity;local name=G and G.Confirmed and G.Confirmed()or nil
    GV.lastName=name;GV.lastKey=name and G.GuildKey and G.GuildKey(name)or nil
    return GV.lastName,GV.lastKey
end
function GV.GuildKey()
    if Z.offlineOnly or not Z.db then return nil end
    local _,key=guildInfo();return key
end
local rosterRev,rosterGuild,rosterState
local function roster()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil end
    if rosterRev~=info.revision or rosterGuild~=info.guild or not rosterState then
        local ids,names={},{}
        for _,m in ipairs(info.members)do if m.id then ids[m.id]=true;names[m.id]=m.name end end
        rosterState={ids=ids,names=names};rosterRev=info.revision;rosterGuild=info.guild
    end
    rosterState.complete=info.complete==true
    return rosterState
end
-- true / false / nil (unknown): is this identity on the guild list.
local function listed(id)
    local r=roster();if not r or type(id)~="string"then return nil end
    if r.ids[id]then return true end
    if r.complete then return false end
    return nil
end
local function nameOf(id,fallback)
    local r=roster();local n=r and r.names[id]
    if L.Text(n,113)then return n end
    return L.Text(fallback,113)and fallback or id
end
-- true / false / nil and the rank index (0 = guild master), see GuildStatus.OfficerState.
local function officerState(id)
    local GS=Z.GuildStatus
    if not(GS and GS.OfficerState)then return nil end
    return GS.OfficerState(id)
end
-- 'officer' / 'member' / nil (no confirmed guild or offline mode); second value: whether the own right is certain.
function GV.Role()
    local me=ownID();if not me or not GV.GuildKey()then return nil end
    local on=officerState(me)
    if on==true then return"officer",true end
    return"member",on==false
end

-- Records ------------------------------------------------------------------------------------------------------------------------
local function sentSum(ships)local n=0;for _,s in ipairs(ships)do n=n+s.qty end;return n end
local function encStatic(R)
    return table.concat({esc(R.req),esc(R.reqName),tostring(R.item),esc(R.var or""),esc(R.name or""),tostring(R.qty),R.partial and"1"or"0",esc(R.reason),tostring(R.at)},";")
end
local function staticSum(R)return hash(encStatic(R))end
local function encDyn(R)
    local ss=R.hasStatic==true and staticSum(R)or R.ss
    local ships,hist={},{}
    for _,s in ipairs(R.ships or{})do ships[#ships+1]=esc(s.sid)..":"..s.qty..":"..s.at..":"..esc(s.by or"")end
    for _,h in ipairs(R.hist or{})do hist[#hist+1]=h.at..":"..h.op..":"..esc(h.by or"")..":"..(h.n or"")end
    local check=R.check==true and"T"or type(R.check)=="string"and"S"..esc(R.check)or""
    return table.concat({ss,R.term,R.rev,R.no,STATE_CODE[R.state],esc(R.coord or""),esc(R.coordName or""),esc(R.handler or""),esc(R.handlerName or""),
        sentSum(R.ships or{}),esc(R.fb or""),check,R.cancelAsked and"1"or"0",R.upd,table.concat(ships,","),table.concat(hist,",")},";")
end
-- loose: n is only the upper limit of the number of items (lists), else exactly n fields.
local function split(text,sep,n,loose)
    if type(text)~="string"or#text>6000 then return nil end
    local out={}
    for item in(text..sep):gmatch("([^"..sep.."]*)"..sep)do out[#out+1]=item;if n and#out>n then return nil end end
    if n and not loose and#out~=n then return nil end
    return out
end
local function decStatic(rid,text)
    if not ridOK(rid)then return nil end
    local f=split(text,";",9);if not f then return nil end
    local req,reqName,var,name,reason=unesc(f[1]),unesc(f[2]),unesc(f[4]),unesc(f[5]),unesc(f[8])
    local item,qty,at=whole(f[3],1,GV.ITEM_MAX),whole(f[6],1,GV.QTY_MAX),whole(f[9],1,4102444799)
    if not(req and reqName and var and name and reason and item and qty and at)or f[7]~="0"and f[7]~="1"then return nil end
    if not identityOK(req)or hash(req)~=rid:sub(1,8)or not L.Text(reqName,113)or not varOK(var)or not L.Text(name,GV.NAME_MAX,true)or not freeText(reason,GV.REASON_MAX,1)then return nil end
    return{id=rid,req=req,reqName=reqName,item=item,var=var,name=name,qty=qty,partial=f[7]=="1",reason=reason,at=at}
end
local function optIdentity(s)
    if s==""then return nil,true end
    s=unesc(s);if s and identityOK(s)then return s,true end
    return nil,false
end
local function optName(s)
    if s==""then return nil,true end
    s=unesc(s);if s and L.Text(s,113)then return s,true end
    return nil,false
end
local function decDyn(text)
    local f=split(text,";",16);if not f then return nil end
    local ss,term,rev,no,state=f[1],whole(f[2],0,100000),whole(f[3],0,1000000),whole(f[4],0,999999),CODE_STATE[f[5]]
    if not sumOK(ss)or not term or not rev or not no or not state then return nil end
    local coord,ok1=optIdentity(f[6]);local coordName,ok2=optName(f[7]);local handler,ok3=optIdentity(f[8]);local handlerName,ok4=optName(f[9])
    if not(ok1 and ok2 and ok3 and ok4)then return nil end
    local fb=unesc(f[11]);if not fb or not freeText(fb,GV.FB_MAX,0)then return nil end
    local check
    if f[12]=="T"then check=true
    elseif f[12]:sub(1,1)=="S"then check=unesc(f[12]:sub(2));if not check or not freeText(check,GV.CHECK_MAX,1)then return nil end
    elseif f[12]~=""then return nil end
    if f[13]~="0"and f[13]~="1"then return nil end
    local upd=whole(f[14],0,4102444799);if not upd then return nil end
    local ships,seen={},{}
    if f[15]~=""then
        local list=split(f[15],",",GV.SHIPS_MAX,true);if not list then return nil end
        for _,item in ipairs(list)do
            local p=split(item,":",4);if not p then return nil end
            local sid,by,qty,at=unesc(p[1]),unesc(p[4]),whole(p[2],1,GV.QTY_MAX),whole(p[3],1,4102444799)
            if not sid or not sidOK(sid)or seen[sid]or not by or not L.Text(by,113,true)or not qty or not at then return nil end
            seen[sid]=true;ships[#ships+1]={sid=sid,qty=qty,at=at,by=by}
        end
    end
    local sent=whole(f[10],0,GV.QTY_MAX*GV.SHIPS_MAX);if not sent or sent~=sentSum(ships)then return nil end
    local hist={}
    if f[16]~=""then
        local list=split(f[16],",",GV.HIST_MAX,true);if not list then return nil end
        for _,item in ipairs(list)do
            local p=split(item,":",4);if not p then return nil end
            local at,by=whole(p[1],1,4102444799),unesc(p[3])
            local n=p[4]~=""and whole(p[4],0,GV.QTY_MAX)or nil
            if not at or#p[2]~=1 or not HIST_OPS:find(p[2],1,true)or not by or not L.Text(by,113,true)or p[4]~=""and not n then return nil end
            hist[#hist+1]={at=at,op=p[2],by=by,n=n}
        end
    end
    return{ss=ss,term=term,rev=rev,no=no,state=state,coord=coord,coordName=coordName,handler=handler,handlerName=handlerName,sent=sent,fb=fb~=""and fb or nil,
        check=check,cancelAsked=f[13]=="1",upd=upd,ships=ships,hist=hist}
end
-- Encoders return nil for an unusable record instead of raising.
function GV.Encode.Static(R)local ok,t=pcall(encStatic,R);return ok and t or nil end
function GV.Encode.Dynamic(R)local ok,t=pcall(encDyn,R);return ok and t or nil end
function GV.Decode.Static(rid,text)return decStatic(rid,text)end
function GV.Decode.Dynamic(text)return decDyn(text)end

-- Stored data --------------------------------------------------------------------------------------------------------------------
local function cleanPending(p)
    if type(p)~="table"or type(p.op)~="string"or#p.op~=1 or not("carsxzkg"):find(p.op,1,true)or not L.Int(p.at,1,4102444799)then return nil end
    local base=type(p.base)=="table"and p.base or{}
    local out={op=p.op,at=p.at,base={term=L.Int(base.term,0,100000)and base.term or 0,rev=L.Int(base.rev,0,1000000)and base.rev or 0},args={}}
    if type(p.args)=="table"then
        local n=0
        for k,v in pairs(p.args)do
            local tv=type(v)
            if type(k)=="string"and#k<=16 and n<8 and(tv=="boolean"or tv=="number"and v==v or tv=="string"and#v<=512)then out.args[k]=v;n=n+1 end
        end
    end
    return out
end
local function cleanRec(rid,raw)
    if type(raw)~="table"then return nil end
    local R
    if raw.hasStatic==true then
        local ok,t=pcall(function()return decStatic(rid,encStatic(raw))end)
        if not ok or not t then return nil end
        R=t;R.hasStatic=true
    elseif sumOK(raw.ss)then R={id=rid,hasStatic=false,ss=raw.ss}
    else return nil end
    local ok,d=pcall(function()return decDyn(encDyn(raw))end)
    if not ok or not d then return nil end
    for _,k in ipairs(DYN_KEYS)do R[k]=d[k]end
    if R.hasStatic then
        if R.sent>R.qty then return nil end
        if raw.delivery=="pending"or raw.delivery=="delivered"then R.delivery=raw.delivery end
        if L.Text(raw.target,113)then R.target=raw.target end
        if L.Int(raw.tries,0,100000)then R.tries=raw.tries end
        if L.Int(raw.lastTry,0,4102444799)then R.lastTry=raw.lastTry end
    end
    R.pendingOp=cleanPending(raw.pendingOp)
    R.conflict=raw.conflict==true or nil
    return R
end
local function cleanChar(raw)
    local C={seq=L.Int(raw.seq,0,2147483646)and raw.seq or 0,no=L.Int(raw.no,0,999999)and raw.no or 0,recs={},tombs={},reported={}}
    if type(raw.recs)=="table"then
        local n=0
        for rid,r in pairs(raw.recs)do
            if n<GV.RECS_MAX and ridOK(rid)then
                local R=cleanRec(rid,r)
                if R then C.recs[rid]=R;n=n+1;if R.no>C.no then C.no=R.no end end
            end
        end
    end
    if type(raw.tombs)=="table"then
        local n=0
        for rid,t in pairs(raw.tombs)do
            if n<GV.TOMBS_MAX and ridOK(rid)and type(t)=="table"and CLOSED[t.s]and L.Int(t.t,0,100000)and L.Int(t.v,0,1000000)and L.Int(t.at,1,4102444799)then
                C.tombs[rid]={s=t.s,t=t.t,v=t.v,at=t.at};n=n+1
            end
        end
    end
    if type(raw.reported)=="table"then
        local n=0
        for key,at in pairs(raw.reported)do
            if n<GV.REPORTED_MAX and type(key)=="string"and#key<=60 and L.Int(at,1,4102444799)then C.reported[key]=at;n=n+1 end
        end
    end
    return C
end
local function root()
    if Z.offlineOnly then return nil end
    local base=ZenialCommunityDB;if type(base)~="table"then return nil end
    local s=base.guildVault
    if GV.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local list={}
            for key,raw in pairs(s.guilds)do
                if type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)and type(raw.chars)=="table"then
                    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444799)and raw.seen or now,chars={}}
                    local n=0
                    for id,c in pairs(raw.chars)do
                        if type(id)=="string"and#id<=113 and type(c)=="table"and n<GV.CHARS_MAX then g.chars[id]=cleanChar(c);n=n+1 end
                    end
                    list[#list+1]={key=key,g=g}
                end
            end
            table.sort(list,function(x,y)if x.g.seen~=y.g.seen then return x.g.seen>y.g.seen end;return x.key<y.key end)
            for i=1,math.min(#list,GV.GUILD_MAX)do fresh.guilds[list[i].key]=list[i].g end
        end
        base.guildVault=fresh;GV.cleaned=fresh;s=fresh
    end
    return s
end
-- The data of the own character in the own guild (created on demand); nil without a confirmed guild.
local function cur(create)
    local key=GV.GuildKey();local me=ownID();if not key or not me then return nil end
    local s=root();if not s then return nil end
    local g=s.guilds[key]
    if not g then
        if not create or not L.Text(GV.lastName,64)then return nil end
        g={name=GV.lastName,seen=A.Now(),chars={}};s.guilds[key]=g
        while count(s.guilds)>GV.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil
        end
    end
    local C=g.chars[me]
    if not C then
        if not create or count(g.chars)>=GV.CHARS_MAX then return nil end
        C={seq=0,no=0,recs={},tombs={},reported={}};g.chars[me]=C
    end
    return C,g,key
end
local function fire(rid,kind)
    GV.rev=GV.rev+1
    local copy={};for i,fn in ipairs(GV.listeners)do copy[i]=fn end
    for _,fn in ipairs(copy)do pcall(fn,rid,kind)end
end
local function tombify(C,rid,R,now)
    C.tombs[rid]={s=R.state,t=R.term,v=R.rev,at=now};C.recs[rid]=nil
    if count(C.tombs)>GV.TOMBS_MAX then
        local oldest;for k,t in pairs(C.tombs)do if not oldest or t.at<C.tombs[oldest].at then oldest=k end end
        C.tombs[oldest]=nil
    end
end
-- Makes room for one more record: the oldest finished one becomes a mark.
local function makeRoom(C,now)
    if count(C.recs)<GV.RECS_MAX then return true end
    local oldest
    for rid,R in pairs(C.recs)do if CLOSED[R.state]and(not oldest or R.upd<C.recs[oldest].upd or R.upd==C.recs[oldest].upd and rid<oldest)then oldest=rid end end
    if not oldest then return false end
    tombify(C,oldest,C.recs[oldest],now);return true
end
local function openOf(C,id,except)
    local n=0
    for rid,R in pairs(C.recs)do if R.req==id and rid~=except and not CLOSED[R.state]then n=n+1 end end
    return n
end

-- Reading ----------------------------------------------------------------------------------------------------------------------------
function GV.Get(rid)local C=cur(false);return C and C.recs[rid]or nil end
local function byAge(a,b)if a.at~=b.at then return a.at<b.at end;return a.id<b.id end
local function byNewest(a,b)if a.upd~=b.upd then return a.upd>b.upd end;return a.id>b.id end
function GV.List(kind)
    local C=cur(false);local me=ownID();local out={}
    if not C or not me then return out end
    local role=GV.Role();local officer=role=="officer"
    for _,R in pairs(C.recs)do
        if R.hasStatic and(officer or R.req==me)then
            local closed,mine=CLOSED[R.state]==true,R.req==me
            local take
            if kind=="mine"then take=mine
            elseif kind=="open"then take=R.state=="open"and not mine
            elseif kind=="own"then take=R.handler==me and not closed
            elseif kind=="claimed"then take=R.state=="claimed"and not mine
            elseif kind=="approved"then take=(R.state=="approved"or R.state=="partial")and not mine
            elseif kind=="inbox"then take=not closed and not mine
            elseif kind=="closed"then take=closed end
            if take then out[#out+1]=R end
        end
    end
    table.sort(out,function(a,b)
        local ca,cb=CLOSED[a.state]==true,CLOSED[b.state]==true
        if ca~=cb then return cb end
        if ca then return byNewest(a,b)end
        return byAge(a,b)
    end)
    return out
end
function GV.OpenCount()
    local role,certain=GV.Role();if role~="officer"or not certain then return 0 end
    return#GV.List("open")
end
function GV.Duplicate(item)
    local C=cur(false);local me=ownID();if not C or not me then return nil end
    local found
    for rid,R in pairs(C.recs)do if R.req==me and R.item==item and not CLOSED[R.state]and(not found or rid<found)then found=rid end end
    return found
end
-- One code for the display: conflict, check, unsent, waiting, shipPending, actPending, cancelAsked, else the state.
function GV.Status(R)
    if type(R)~="table"then return nil end
    -- A finished request shows its end; the diverging state is then only a note in the detail.
    if R.conflict and not(CLOSED[R.state]and not R.pendingOp)then return"conflict"end
    if R.check then return"check",type(R.check)=="string"and R.check or nil end
    if R.delivery=="pending"then
        if(R.tries or 0)==0 then return"unsent"end
        return"waiting",R.target
    end
    local p=R.pendingOp
    if p then
        if p.op=="s"then return"shipPending",p.args and p.args.qty end
        return"actPending",p.op
    end
    if R.cancelAsked and not CLOSED[R.state]then return"cancelAsked",R.handlerName end
    local extra
    if R.state=="claimed"or R.state=="approved"or R.state=="partial"then extra=R.handlerName end
    return R.state,extra
end
function GV.Index()
    local C=cur(false);local out={}
    if not C then return out end
    for rid,R in pairs(C.recs)do out[#out+1]={id=rid,term=R.term,rev=R.rev,closed=CLOSED[R.state]==true,hasStatic=R.hasStatic==true}end
    for rid,t in pairs(C.tombs)do out[#out+1]={id=rid,term=t.t,rev=t.v,closed=true,hasStatic=false}end
    table.sort(out,function(a,b)return a.id<b.id end)
    return out
end
-- History entries of all known requests, newest first. filter: since (time), op (letter), req (identity), rid.
function GV.Events(filter)
    local C=cur(false);local me=ownID();local out={}
    if not C then return out end
    filter=type(filter)=="table"and filter or{}
    local officer=GV.Role()=="officer"
    for rid,R in pairs(C.recs)do
        if R.hasStatic and(officer or R.req==me)and(not filter.rid or filter.rid==rid)and(not filter.req or filter.req==R.req)then
            for i,h in ipairs(R.hist)do
                if(not filter.since or h.at>=filter.since)and(not filter.op or filter.op==h.op)then
                    out[#out+1]={at=h.at,rid=rid,no=R.no,op=h.op,by=h.by,n=h.n,req=R.req,reqName=R.reqName,item=R.item,name=R.name,qty=R.qty,sent=R.sent,i=i}
                end
            end
        end
    end
    table.sort(out,function(a,b)
        if a.at~=b.at then return a.at>b.at end
        if a.rid~=b.rid then return a.rid>b.rid end
        return a.i>b.i
    end)
    return out
end
function GV.Revision()return GV.rev end
-- Marks of the reports in the officer chat (GuildVaultNotify.lua): key = rid..':'..event. They go with the request (Prune, dropForeign).
function GV.Reported(key)local C=cur(false);return C and C.reported[key]or nil end
function GV.MarkReported(key)
    local C=cur(false)
    if not C or type(key)~="string"or#key>60 then return false end
    local rid=key:match("^([^:]+)")
    if not rid or not C.recs[rid]then return false end
    if C.reported[key]==nil and count(C.reported)>=GV.REPORTED_MAX then
        local oldest;for k,at in pairs(C.reported)do if not oldest or at<C.reported[oldest]then oldest=k end end
        if oldest then C.reported[oldest]=nil end
    end
    C.reported[key]=math.max(1,A.Now());return true
end
-- For the network module: tells the listeners about a change of a record that GuildVaultNet made on the stored data itself.
function GV.Touch(rid,kind)fire(rid,kind or"state")end
function GV.OnChange(fn)if type(fn)=="function"then GV.listeners[#GV.listeners+1]=fn end;return fn end
function GV.RemoveOnChange(fn)for i=#GV.listeners,1,-1 do if GV.listeners[i]==fn then table.remove(GV.listeners,i)end end end

-- Items ------------------------------------------------------------------------------------------------------------------------------
-- A link or an item ID: {item,var,name,link,quality,icon,bind} (bind = bind type of the game, 1 = on pickup) or nil.
function GV.ParseItem(text)
    if type(text)~="string"or#text>256 or not A.Safe(text)then return nil end
    local id,name=A.ResolveItem(text)
    if not L.Int(id,1,GV.ITEM_MAX)then return nil end
    local var=text:match("|Hitem:([%d:%-]*)|h")
    if not var or not varOK(var)then var=tostring(id)end
    local out={item=id,var=var,name=type(name)=="string"and(name:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""):gsub("|[Hh]",""))or""}
    if not L.Text(out.name,GV.NAME_MAX,true)then out.name=""end
    local info=type(C_Item)=="table"and C_Item.GetItemInfo or GetItemInfo
    if type(info)=="function"then
        local got={pcall(info,id)}
        if got[1]and A.Safe(unpack(got,2,15))then
            if type(got[2])=="string"and L.Text(got[2],GV.NAME_MAX,true)then out.name=got[2]end
            if type(got[3])=="string"and#got[3]<=256 then out.link=got[3]end
            if type(got[4])=="number"then out.quality=got[4]end
            if got[11]~=nil then out.icon=got[11]end
            if type(got[15])=="number"then out.bind=got[15]end
        end
    end
    return out
end
function GV.Validate(input)
    if type(input)~="table"or not L.Int(input.item,1,GV.ITEM_MAX)then return false,"item"end
    if input.var~=nil and not varOK(input.var)or input.name~=nil and not L.Text(input.name,GV.NAME_MAX,true)then return false,"item"end
    if not L.Int(input.qty,1,GV.QTY_MAX)then return false,"qty"end
    if not freeText(input.reason,GV.REASON_MAX,1)or input.partial~=nil and type(input.partial)~="boolean"then return false,"text"end
    return true
end

-- Creating --------------------------------------------------------------------------------------------------------------------------
function GV.Create(input)
    local ok,code=GV.Validate(input);if not ok then return nil,code end
    local me,myName=ownID();local C=cur(true)
    if not C or not me or listed(me)==false then return nil,"member"end
    if GV.Duplicate(input.item)then return nil,"dup"end
    if openOf(C,me)>=GV.OPEN_MAX then return nil,"limit"end
    local now=A.Now()
    if not makeRoom(C,now)then return nil,"limit"end
    C.seq=C.seq+1
    local rid=hash(me).."-"..now.."-"..C.seq
    local reqName=nameOf(me,myName)
    C.recs[rid]={id=rid,req=me,reqName=reqName,item=input.item,var=input.var or tostring(input.item),name=input.name or"",qty=input.qty,partial=input.partial==true,
        reason=input.reason,at=now,term=0,rev=0,no=0,state="open",ships={},sent=0,hist={{at=now,op="n",by=reqName,n=input.qty}},upd=now,
        delivery="pending",tries=0,hasStatic=true}
    fire(rid,"created")
    return rid
end

-- Operations ------------------------------------------------------------------------------------------------------------------------
local function addHist(R,now,op,by,n)
    local h=R.hist;if#h>=GV.HIST_MAX then table.remove(h,2)end
    h[#h+1]={at=now,op=op,by=by,n=n}
end
local function hasSid(R,sid)for _,s in ipairs(R.ships)do if s.sid==sid then return true end end;return false end
-- Checks an operation; returns false,code or true,change (function or nil for "nothing to do"),history letter,history number.
-- check (a dry run without arguments) leaves the argument checks out.
local function plan(R,op,actor,actorName,args,now,check)
    local st=R.state
    if op=="z"then
        if actor~=R.req then return false,"right"end
        if CLOSED[st]then return false,"state"end
        if st=="open"then return true,function()R.state="cancelled";R.handler,R.handlerName=nil,nil end,"z"end
        if R.cancelAsked then return true,nil end
        return true,function()R.cancelAsked=true end,"z"
    end
    local on,rank=officerState(actor)
    if op=="t"then
        -- the guild master, or any officer when the coordinator is surely no officer any more; never on the own request
        if on~=true or rank~=0 and not(R.coord and officerState(R.coord)==false)then return false,"right"end
        if actor==R.req then return false,"own"end
        if CLOSED[st]then return false,"state"end
        return true,function()
            R.term=R.term+1;R.rev=0;R.coord=actor;R.coordName=actorName
            if st=="approved"or st=="partial"then R.check=R.check or true end
        end,"t"
    end
    if on~=true then return false,"right"end
    if op=="g"then
        if actor~=R.coord then return false,"right"end
        if CLOSED[st]then return false,"state"end
        local nid,nname=args.id,nil
        if not check then
            if not identityOK(nid)or officerState(nid)~=true then return false,"right"end
            if nid==actor then return false,"state"end
            nname=nameOf(nid,args.name)
        end
        return true,function()R.term=R.term+1;R.rev=0;R.coord=nid;R.coordName=nname end,"g"
    end
    if op=="k"then
        if CLOSED[st]then return false,"state"end
        local clear=args.on==false
        if not(actor==R.handler or actor==R.coord or rank==0 and clear)then return false,"right"end
        local text=args.text
        if not clear and text~=nil and not freeText(text,GV.CHECK_MAX,1)then return false,"text"end
        if clear and not R.check then return true,nil end
        return true,function()if clear then R.check=nil else R.check=text or true end end,"k"
    end
    if op~="c"and op~="a"and op~="r"and op~="s"and op~="x"then return false,"state"end
    if actor==R.req then return false,"own"end
    if op=="s"and not check and hasSid(R,args.sid)then return true,nil end
    if CLOSED[st]then return false,"state"end
    if op=="c"then
        if st~="open"then return false,"state"end
        return true,function()R.state="claimed";R.handler=actor;R.handlerName=actorName end,"c"
    end
    local from=op=="a"and{claimed=true}or op=="s"and{approved=true,partial=true}or{claimed=true,approved=true,partial=true}
    if not from[st]then return false,"state"end
    if actor~=R.handler then return false,"right"end
    if op=="a"then return true,function()R.state="approved"end,"a"end
    if op=="x"then
        if not check and not freeText(args.text,GV.FB_MAX,1)then return false,"text"end
        return true,function()R.state="rejected";R.fb=args.text end,"x"
    end
    if R.check then return false,"check"end
    if op=="r"then return true,function()R.state="open";R.handler,R.handlerName=nil,nil end,"r"end
    local q=args.qty
    if not check then
        if not sidOK(args.sid)or args.note~=nil and not freeText(args.note,GV.FB_MAX,0)then return false,"text"end
        local rest=R.qty-R.sent
        if not L.Int(q,1,rest)or q<rest and not R.partial or#R.ships>=GV.SHIPS_MAX then return false,"qty"end
    end
    local note=args.note
    return true,function()
        R.ships[#R.ships+1]={sid=args.sid,qty=q,at=now,by=actorName};R.sent=R.sent+q
        R.state=R.sent>=R.qty and"done"or"partial"
        if note and note~=""then R.fb=note end
    end,"s",q
end
local function apply(rid,op,actor,actorName,args,now,dry)
    local C=cur(false);local R=C and C.recs[rid]
    if not R or not R.hasStatic then return false,"state"end
    if type(op)~="string"or type(actor)~="string"then return false,"right"end
    now=now or A.Now()
    actorName=nameOf(actor,actorName)
    local check=args==nil
    args=type(args)=="table"and args or{}
    -- A command carries the state it expects (args.expect = {term,rev}); a repeated shipment is answered with success all the same.
    local ex=args.expect
    if type(ex)=="table"and(ex.term~=R.term or ex.rev~=R.rev)and not(op=="s"and hasSid(R,args.sid))then return false,"stale"end
    local ok,change,hop,n=plan(R,op,actor,actorName,args,now,check)
    if not ok then return false,change end
    if dry or not change then return true end
    change()
    R.rev=R.rev+1;R.upd=now;addHist(R,now,hop,actorName,n)
    if actor==ownID()and R.pendingOp and R.pendingOp.op==op then R.pendingOp=nil end
    fire(rid,"state")
    return true
end
function GV.Apply(rid,op,actorId,actorName,args,now)return apply(rid,op,actorId,actorName,type(args)=="table"and args or{},now,false)end
function GV.Can(rid,op,args)
    local me=ownID();local C=cur(false);local R=C and C.recs[rid]
    if not me or not R then return false,"state"end
    if R.pendingOp then return false,"busy"end
    return apply(rid,op,me,select(2,ownID()),args,A.Now(),true)
end
-- A click of the player. The coordinator applies it at once; everybody else keeps it as a pending operation (the network sends it).
function GV.Act(rid,op,args)
    local me,myName=ownID();local C=cur(false);local R=C and C.recs[rid]
    if not me or not R then return false,"state"end
    if R.pendingOp then return false,"busy"end
    local now=A.Now()
    local copy={};for k,v in pairs(type(args)=="table"and args or{})do copy[k]=v end
    if op=="s"and copy.sid==nil then C.seq=C.seq+1;copy.sid=hash(me).."-"..now.."-"..C.seq end
    local ok,code=apply(rid,op,me,myName,copy,now,true)
    if not ok then return false,code end
    if op=="t"or R.coord==me and R.term>0 then return apply(rid,op,me,myName,copy,now,false)end
    R.pendingOp={op=op,args=copy,at=now,base={term=R.term,rev=R.rev}}
    fire(rid,"state")
    return true,"pending"
end
function GV.Withdraw(rid)
    local me=ownID();local C=cur(false);local R=C and C.recs[rid]
    if not me or not R or R.req~=me then return false end
    if R.delivery=="pending"and(R.tries or 0)==0 and not R.lastTry and R.term==0 and not R.pendingOp then
        C.recs[rid]=nil;fire(rid,"removed");return true
    end
    return(GV.Act(rid,"z"))
end
-- The coordinator takes a new request. Repeated: true,"same".
function GV.Accept(static,senderId,senderName,now)
    now=now or A.Now()
    local me,myName=ownID();local C=cur(true)
    if not C or not me then return false,"member"end
    local role,certain=GV.Role();if role~="officer"or not certain then return false,"right"end
    if type(static)~="table"or not ridOK(static.id)then return false,"text"end
    local ok,s=pcall(function()return decStatic(static.id,encStatic(static))end)
    if not ok or not s then return false,"text"end
    if senderId~=s.req then return false,"right"end
    if listed(s.req)==false then return false,"member"end
    if s.at>now+GV.SLACK then return false,"stale"end
    if C.tombs[s.id]then return false,"state"end
    local R=C.recs[s.id]
    if R then
        if R.hasStatic and staticSum(R)~=staticSum(s)then return false,"text"end
        if R.term>0 then return R.coord==me and true or false,R.coord==me and"same"or"state"end
    else
        if not makeRoom(C,now)then return false,"limit"end
    end
    if openOf(C,s.req,s.id)>=GV.OPEN_MAX then return false,"limit"end
    local reqName=nameOf(s.req,senderName or s.reqName)
    local isNew=R==nil
    if isNew then R={ships={},sent=0,hist={}};C.recs[s.id]=R end
    if#R.hist==0 then R.hist[1]={at=s.at,op="n",by=reqName,n=s.qty}end
    for k,v in pairs(s)do R[k]=v end
    R.reqName=reqName;R.hasStatic=true;R.ss=nil
    C.no=C.no+1
    R.no=C.no;R.term=1;R.rev=1;R.state="open";R.coord=me;R.coordName=myName;R.handler,R.handlerName=nil,nil
    R.upd=now
    if R.req==me then R.delivery="delivered"else R.delivery=nil end
    fire(s.id,isNew and"created"or"state")
    return true
end

-- Merging a received state ---------------------------------------------------------------------------------------------------------
local function order(t)return t.term*10000000+t.rev end
local function takeDyn(R,d,C)
    local diverged,ships,sum=false,d.ships,d.sent
    if R.hasStatic and#R.ships>0 then
        local have={};for _,s in ipairs(d.ships)do have[s.sid]=true end
        ships={};for i,s in ipairs(d.ships)do ships[i]=s end
        for _,s in ipairs(R.ships)do
            if not have[s.sid]then
                diverged=true
                if sum+s.qty<=R.qty and#ships<GV.SHIPS_MAX then ships[#ships+1]=s;sum=sum+s.qty end
            end
        end
    end
    local old=R.pendingOp
    for _,k in ipairs(DYN_KEYS)do R[k]=d[k]end
    R.ships,R.sent=ships,sum
    if diverged then R.check=d.check or true end
    if not R.hasStatic then R.ss=d.ss end
    if R.coord then R.coordName=nameOf(R.coord,R.coordName)end
    if R.handler then R.handlerName=nameOf(R.handler,R.handlerName)end
    R.conflict=nil
    if old then
        -- A shipment waits until a state contains its sid; every other operation is answered by a higher state.
        if old.op=="s"then if old.args and hasSid(R,old.args.sid)then R.pendingOp=nil end else R.pendingOp=nil end
    end
    if d.no>C.no then C.no=d.no end
end
-- Shipments of a state that is not taken: unknown ones set the check mark; the coordinator takes them over.
local function noteShips(C,R,d,now)
    local changed=false
    for _,s in ipairs(d.ships)do
        if not hasSid(R,s.sid)then
            if not R.check then R.check=true;changed=true end
            if R.coord==ownID()and R.hasStatic and R.sent+s.qty<=R.qty and#R.ships<GV.SHIPS_MAX then
                R.ships[#R.ships+1]=s;R.sent=R.sent+s.qty
                R.state=R.sent>=R.qty and"done"or"partial"
                R.rev=R.rev+1;R.upd=now;addHist(R,now,"s",s.by,s.qty);changed=true
            end
        end
    end
    return changed
end
-- Same order, different content, different coordinators (a handover and a takeover at the same time): the smaller coordinator id wins.
local function tieWinner(R,d)
    if R.coord and d.coord and R.coord~=d.coord then return d.coord<R.coord and"take"or"keep"end
end
-- 'new', 'newer', 'same', 'older', 'conflict' or 'rejected'. dynamic and static are decoded tables (Decode.*); one of them may be nil.
function GV.Merge(rid,dynamic,static,now)
    now=now or A.Now()
    local C=cur(true);if not C or not ridOK(rid)or dynamic==nil and static==nil then return"rejected"end
    local d,s
    if dynamic~=nil then
        local ok,t=pcall(function()return decDyn(encDyn(dynamic))end);if not ok or not t then return"rejected"end
        d=t
    end
    if static~=nil then
        if type(static)~="table"then return"rejected"end
        local ok,t=pcall(function()return decStatic(rid,encStatic(static))end);if not ok or not t then return"rejected"end
        s=t
    end
    local tomb=C.tombs[rid]
    if tomb then
        if d and not CLOSED[d.state]then return order(d)>order({term=tomb.t,rev=tomb.v})and"rejected"or"older"end
        return d and"same"or"older"
    end
    if s and d and d.ss~=staticSum(s)then return"rejected"end
    local me=ownID()
    local R=C.recs[rid]
    if not R then
        -- nothing is known and the last state is older than marks are kept: a copy that came back from far away is not taken
        if d and now-d.upd>GV.KEEP+GV.TOMB_KEEP then return"rejected"end
        if s and listed(s.req)==false then return"rejected"end
        if not makeRoom(C,now)then return"rejected"end
        if s then
            R={id=rid,req=s.req,reqName=nameOf(s.req,s.reqName),item=s.item,var=s.var,name=s.name,qty=s.qty,partial=s.partial,reason=s.reason,at=s.at,hasStatic=true,
                term=0,rev=0,no=0,state="open",ships={},sent=0,hist={},upd=s.at}
            if s.req==me then R.delivery="delivered"end
        else R={id=rid,hasStatic=false,ss=d.ss,term=0,rev=0,no=0,state="open",ships={},sent=0,hist={},upd=now}end
        if d then
            if s and d.sent>s.qty then return"rejected"end
            takeDyn(R,d,C)
        end
        C.recs[rid]=R
        fire(rid,R.hasStatic and"created"or"sync")
        return"new"
    end
    local filled=false
    if s then
        if R.hasStatic then
            if staticSum(R)~=staticSum(s)then return"rejected"end
        else
            if R.ss and staticSum(s)~=R.ss then return"rejected"end
            R.req,R.reqName,R.item,R.var,R.name,R.qty,R.partial,R.reason,R.at=s.req,nameOf(s.req,s.reqName),s.item,s.var,s.name,s.qty,s.partial,s.reason,s.at
            R.hasStatic=true;filled=true
            if s.req==me then R.delivery="delivered"end
        end
    end
    if not d then if filled then fire(rid,"sync")end;return filled and"newer"or"same"end
    if R.hasStatic and d.ss~=staticSum(R)then return"rejected"end
    if R.hasStatic and d.sent>R.qty then return"rejected"end
    local mine,theirs=order(R),order(d)
    if CLOSED[R.state]then
        if theirs>mine and not CLOSED[d.state]then return"rejected"end
        if theirs>mine then takeDyn(R,d,C);fire(rid,"state");return"newer"end
        for _,x in ipairs(d.ships)do if not hasSid(R,x.sid)then R.conflict=true;fire(rid,"state");break end end
        if theirs==mine then
            if hash(encDyn(R))==hash(encDyn(d))then return"same"end
            local w=tieWinner(R,d)
            if w=="take"and CLOSED[d.state]then takeDyn(R,d,C);fire(rid,"state");return"newer"end
            if w=="keep"then return"older"end
            R.conflict=true;fire(rid,"state");return"conflict"
        end
        return"older"
    end
    if theirs>mine then takeDyn(R,d,C);fire(rid,"state");return"newer"end
    if theirs==mine then
        if hash(encDyn(R))==hash(encDyn(d))then if filled then fire(rid,"sync")end;return"same"end
        local w=tieWinner(R,d)
        if w=="take"then takeDyn(R,d,C);fire(rid,"state");return"newer"end
        if w=="keep"then if noteShips(C,R,d,now)then fire(rid,"state")end;return"older"end
        R.conflict=true;fire(rid,"state");return"conflict"
    end
    if noteShips(C,R,d,now)then fire(rid,"state")end
    return"older"
end
-- An officer reports the request as finished (a mark there) with a state not lower than the own one while this copy is still open:
-- the copy becomes a mark as well, so that it can never be offered again.
function GV.Close(rid,term,rev,now)
    now=now or A.Now()
    local C=cur(false);local R=C and C.recs[rid]
    if not R or CLOSED[R.state]or not L.Int(term,0,100000)or not L.Int(rev,0,1000000)or order(R)>order({term=term,rev=rev})then return false end
    R.state,R.term,R.rev="cancelled",term,rev
    tombify(C,rid,R,now);fire(rid,"removed")
    return true
end

-- Keeping ---------------------------------------------------------------------------------------------------------------------------
local function pruneChar(C,now)
    for rid,R in pairs(C.recs)do if CLOSED[R.state]and now-R.upd>GV.KEEP then tombify(C,rid,R,now)end end
    for rid,t in pairs(C.tombs)do if now-t.at>GV.TOMB_KEEP then C.tombs[rid]=nil end end
    for key,at in pairs(C.reported)do
        local rid=key:match("^([^:]+)")
        if not rid or not C.recs[rid]and not C.tombs[rid]or now-at>GV.TOMB_KEEP then C.reported[key]=nil end
    end
end
-- Finished requests older than 30 days become marks (90 days); open ones never expire.
function GV.Prune(now)
    now=now or A.Now()
    local s=root();local me=ownID();if not s or not me then return false end
    for _,g in pairs(s.guilds)do local C=g.chars[me];if C then pruneChar(C,now)end end
    return true
end
-- Deletes everything of other players (and their marks and reports) in the data of this character.
local function dropForeign(C,me)
    local gone=false
    for rid,R in pairs(C.recs)do if R.req~=me then C.recs[rid]=nil;gone=true end end
    local mine=hash(me)
    for rid in pairs(C.tombs)do if rid:sub(1,8)~=mine then C.tombs[rid]=nil;gone=true end end
    for key in pairs(C.reported)do
        local rid=key:match("^([^:]+)")
        if not rid or not C.recs[rid]and not C.tombs[rid]then C.reported[key]=nil end
    end
    return gone
end
local function checkRights(now,key,me)
    local r=key and roster()
    if r and r.complete and officerState(me)==false then
        GV.strikes=GV.strikes+1
        if GV.strikes>=GV.LOSS_NEED then
            local C=cur(false);if C and dropForeign(C,me)then fire(nil,"role")end
        end
    else GV.strikes=0 end
    if now-GV.loginAt>=GV.LEAVE_WAIT then
        -- Certainly in no guild, or in another one: what belongs to the old guilds goes.
        local none=false
        if not key and type(IsInGuild)=="function"then
            local ok,v=pcall(IsInGuild);none=ok and A.Safe(v)and(not v or v==0)
        end
        if key or none then
            local s=root()
            if s then for gk,g in pairs(s.guilds)do if gk~=key and g.chars[me]then dropForeign(g.chars[me],me)end end end
        end
    end
end
function GV.Tick(now)
    now=type(now)=="number"and now or A.Now()
    if not Z.db or Z.offlineOnly or inCombat()then return false end
    local s=root();local me=ownID();if not s or not me then return false end
    GV.loginAt=GV.loginAt or now
    local _,key=guildInfo()
    if now>=GV.nextPrune then
        GV.nextPrune=now+GV.PRUNE_GAP
        GV.Prune(now)
        local g=key and s.guilds[key];if g then g.seen=A.Now()end
    end
    if now>=GV.nextRights then
        GV.nextRights=now+GV.LOSS_GAP
        checkRights(now,key,me)
    end
    return true
end
function GV.Initialize()
    GV.cleaned=nil;GV.strikes,GV.loginAt,GV.nextPrune,GV.nextRights=0,nil,0,0
    root()
    if GV.Net then GV.Net.Initialize()end
    if GV.Notify then GV.Notify.Initialize()end
    if GV.Bank then GV.Bank.Initialize()end
    if GV.BankShare then GV.BankShare.Initialize()end
end
GV.strikes,GV.nextPrune,GV.nextRights=0,0,0

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");GV.frame=frame
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildVault: Tick",GV.Tick,A.Now())end
    end)
end
return GV
