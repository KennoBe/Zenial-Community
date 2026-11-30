local Z,A=ZenialCommunity,ZenialCommunity.Adapter
-- Community trace for ZENIAL Utility Logging (category "community"). Read-only lounge evidence per
-- member: which native record each client really gets and why ZenialCommunity excludes it.
-- Every Battle.net account ID and game account ID is replaced by ZenialLog.Pseudonym("account", id);
-- BattleTags, account names, character names and notes are never written.
local P={}
Z.LogProbe=P
local CATEGORY="community"
local gameFields={"isOnline","isAppearOffline","isWowMobile","isGameAFK","isGameBusy","isInCurrentRegion",
    "regionID","wowProjectID","factionName","clientProgram"}
local function pseudo(id,kind)
    if (type(id)~="number" and type(id)~="string") or not A.Safe(id) then return "?" end
    return ZenialLog.Pseudonym(kind or "account",id)
end
local function publicFields(value,names)
    if value==nil then return "nil" end
    if not A.PublicTable(value) then return "unavailable" end
    local result={}
    for _,name in ipairs(names) do
        local entry=value[name]
        if A.Safe(entry) then result[name]=entry end
    end
    return result
end
local function friendGameAccounts(count,friendIndex)
    local rows={}
    for index=1,math.min(tonumber(count)or 0,10) do
        local game=A.Call(C_BattleNet.GetFriendGameAccountInfo,friendIndex,index)
        local row=publicFields(game,gameFields)
        if type(row)=="table" and A.PublicTable(game) then row.gameAccount=pseudo(game.gameAccountID,"gameaccount") end
        rows[index]=row
    end
    return rows
end
local function write(kind,...) ZenialLog.Write(CATEGORY,kind,...) end
-- Records when the own Battle.net profile is filled or empty (once, at the start of the recording).
function P.CheckOwnProfile()
    if not C_BattleNet or type(C_BattleNet.GetGameAccountInfoByGUID)~="function" then return end
    local okGuid,guid=pcall(UnitGUID,"player")
    if not okGuid or not A.Safe(guid) or not guid then return end
    local ok,info=pcall(C_BattleNet.GetGameAccountInfoByGUID,guid)
    if not ok or not A.Safe(info) then return end
    local name=type(info)=="table" and info.characterName or nil
    if not A.Safe(name) then return end
    write("COMMUNITY_OWN_STATE",(type(name)=="string" and name~="") and "filled" or "empty")
end
function P.Run()
    local directory=Z.CommunityDirectory
    if not (A.PublicTable and directory and directory.config and C_Club and C_BattleNet) then
        write("COMMUNITY_NOT_READY"); return false
    end
    local _,_,ownGameAccount=A.Call(BNGetInfo)
    write("COMMUNITY_OWN_PROBE",pseudo(ownGameAccount,"gameaccount"),
        publicFields(A.Call(C_BattleNet.GetGameAccountInfoByID,ownGameAccount),gameFields))
    local friends={}
    for index=1,math.min(tonumber((A.Call(BNGetNumFriends)))or 0,500) do
        local account=A.Call(C_BattleNet.GetFriendAccountInfo,index)
        if A.PublicTable(account) and A.Safe(account.bnetAccountID) and account.bnetAccountID then
            friends[account.bnetAccountID]=index
        end
    end
    local logged=0
    for _,clubId in ipairs(directory.config.assignment or {}) do
        local members=A.Call(C_Club.GetClubMembers,clubId)
        for _,memberId in ipairs(A.PublicTable(members) and members or {}) do
            local member=A.Call(C_Club.GetMemberInfo,clubId,memberId)
            if A.PublicTable(member) then
                local accountId,guid=member.bnetAccountId,member.guid
                local isAccountGuid=A.Call(C_AccountInfo and C_AccountInfo.IsGUIDBattleNetAccountType,guid)
                if not accountId and isAccountGuid==true then
                    accountId=A.Call(C_AccountInfo.GetIDFromBattleNetAccountGUID,guid)
                end
                local account=accountId and A.Call(C_BattleNet.GetAccountInfoByID,accountId) or nil
                local game=A.PublicTable(account) and account.gameAccountInfo or nil
                local eligible,reason=directory.Eligible(game)
                local gameId=A.PublicTable(game) and A.Safe(game.gameAccountID) and game.gameAccountID or nil
                local friendIndex=A.Safe(accountId) and accountId and friends[accountId] or nil
                local friendCount=friendIndex and A.Call(C_BattleNet.GetFriendNumGameAccounts,friendIndex)
                write("COMMUNITY_MEMBER",accountId and pseudo(accountId) or "no_account",
                    publicFields(member,{"isSelf","presence"}),isAccountGuid,
                    publicFields(account,{"isFriend","isBattleTagFriend","appearOffline","isAFK","isDND","lastOnlineTime"}),
                    publicFields(game,gameFields),eligible,reason,
                    gameId and pseudo(gameId,"gameaccount") or "no_game_id",
                    friendIndex and friendGameAccounts(friendCount,friendIndex) or "not_friend")
                logged=logged+1
            end
        end
    end
    write("COMMUNITY_PROBE_DONE",logged)
    return true
end
-- Utility loads after Community, so the log API only exists from login on.
function P.Register()
    local log=_G.ZenialLog
    if type(log)~="table" or type(log.RegisterCategory)~="function" then return false end
    return pcall(log.RegisterCategory,{id=CATEGORY,title={"Community","Community"},owner="ZenialCommunity",
        onStart=function() pcall(P.CheckOwnProfile); pcall(P.Run) end})
end
