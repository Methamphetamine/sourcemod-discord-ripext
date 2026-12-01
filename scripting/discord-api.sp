#pragma semicolon 1
#pragma dynamic 50000

#define PLUGIN_VERSION "2.0.0-ripext"

#include <sourcemod>
#include <ripext>
#include "discord.inc"

public Plugin myinfo = {
    name = "Discord API (RIPEXT)",
    author = "Deathknife / Buddy's Ripext Port",
    description = "Discord API using REST in Pawn",
    version = PLUGIN_VERSION,
    url = ""
};

StringMap hRateLimit = null;
StringMap hRateReset = null;
StringMap hRateLeft = null;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
    CreateNative("DiscordBot.GetToken", Native_DiscordBot_Token_Get);
    CreateNative("DiscordBot.SendMessage", Native_DiscordBot_SendMessage);
    CreateNative("DiscordBot.SendMessageToChannelID", Native_DiscordBot_SendMessageToChannel);
    CreateNative("DiscordChannel.SendMessage", Native_DiscordChannel_SendMessage);
    CreateNative("DiscordBot.DeleteMessageID", Native_DiscordBot_DeleteMessageID);
    CreateNative("DiscordBot.DeleteMessage", Native_DiscordBot_DeleteMessage);
    CreateNative("DiscordBot.StartTimer", Native_DiscordBot_StartTimer);
    CreateNative("DiscordBot.GetGuilds", Native_DiscordBot_GetGuilds);
    CreateNative("DiscordBot.GetGuildChannels", Native_DiscordBot_GetGuildChannels);
    CreateNative("DiscordBot.GetGuildRoles", Native_DiscordBot_GetGuildRoles);
    CreateNative("DiscordBot.AddReactionID", Native_DiscordBot_AddReaction);
    CreateNative("DiscordBot.DeleteReactionID", Native_DiscordBot_DeleteReaction);
    CreateNative("DiscordBot.GetReactionID", Native_DiscordBot_GetReaction);
    CreateNative("DiscordBot.GetGuildMembers", Native_DiscordBot_GetGuildMembers);
    CreateNative("DiscordBot.GetGuildMembersAll", Native_DiscordBot_GetGuildMembersAll);
    CreateNative("DiscordWebHook.Send", Native_DiscordWebHook_Send);
    CreateNative("DiscordUser.GetID", Native_DiscordUser_GetID);
    CreateNative("DiscordUser.GetUsername", Native_DiscordUser_GetUsername);
    CreateNative("DiscordUser.GetDiscriminator", Native_DiscordUser_GetDiscriminator);
    CreateNative("DiscordUser.GetAvatar", Native_DiscordUser_GetAvatar);
    CreateNative("DiscordUser.IsVerified", Native_DiscordUser_IsVerified);
    CreateNative("DiscordUser.GetEmail", Native_DiscordUser_GetEmail);
    CreateNative("DiscordUser.IsBot", Native_DiscordUser_IsBot);
    CreateNative("DiscordMessage.GetID", Native_DiscordMessage_GetID);
    CreateNative("DiscordMessage.IsPinned", Native_DiscordMessage_IsPinned);
    CreateNative("DiscordMessage.GetAuthor", Native_DiscordMessage_GetAuthor);
    CreateNative("DiscordMessage.GetContent", Native_DiscordMessage_GetContent);
    CreateNative("DiscordMessage.GetChannelID", Native_DiscordMessage_GetChannelID);
    RegPluginLibrary("discord-api");
    return APLRes_Success;
}

public void OnPluginStart() {
    hRateLeft = new StringMap();
    hRateReset = new StringMap();
    hRateLimit = new StringMap();
}

// ==========================================
// HELPERS
// ==========================================
stock void BuildAuthHeader(HTTPRequest request, DiscordBot Bot) {
    char token[196];
    JsonObjectGetString(view_as<JSONObject>(Bot), "token", token, sizeof(token));
    request.SetHeader("Authorization", "Bot %s", token);
}

stock void UpdateRateLimits(HTTPResponse response, const char[] route) {
    char xRateLimit[16], xRateLeft[16], xRateReset[32];
    bool hasLimit = response.GetHeader("X-RateLimit-Limit", xRateLimit, sizeof(xRateLimit));
    bool hasLeft = response.GetHeader("X-RateLimit-Remaining", xRateLeft, sizeof(xRateLeft));
    bool hasReset = response.GetHeader("X-RateLimit-Reset", xRateReset, sizeof(xRateReset));
    
    if(hasLimit && hasLeft && hasReset) {
        int reset = StringToInt(xRateReset);
        hRateReset.SetValue(route, reset);
        hRateLeft.SetValue(route, StringToInt(xRateLeft));
        hRateLimit.SetValue(route, StringToInt(xRateLimit));
    }
}

stock bool CheckRateLimit(const char[] route) {
    int time = GetTime();
    int resetTime;
    int defLimit = 1;
    hRateLimit.GetValue(route, defLimit);
    if(!hRateReset.GetValue(route, resetTime)) {
        hRateReset.SetValue(route, time + 5);
        hRateLeft.SetValue(route, defLimit - 1);
        return true;
    }
    if(time > resetTime) {
        hRateLeft.SetValue(route, defLimit - 1);
        return true;
    }
    int left;
    hRateLeft.GetValue(route, left);
    if(left <= 0) return false;
    left--;
    hRateLeft.SetValue(route, left);
    return true;
}

stock void SendDiscordGet(DiscordBot bot, const char[] endpoint, const char[] route,
        HTTPRequestCallback callback, any data) {
    if (!CheckRateLimit(route)) {
        DataPack dp = new DataPack();
        dp.WriteCell(bot);
        dp.WriteString(endpoint);
        dp.WriteString(route);
        dp.WriteCell(callback);
        dp.WriteCell(data);
        CreateTimer(1.0, RetryDiscordGet, dp);
        return;
    }

    char url[256];
    FormatEx(url, sizeof(url), "https://discord.com/api/%s", endpoint);

    HTTPRequest request = new HTTPRequest(url);
    if (bot != null) {
        BuildAuthHeader(request, bot);
    }
    request.Get(callback, data);
}

// ==========================================
// RETRY TIMER (если сработал rate limit)
// ==========================================
public Action RetryDiscordGet(Handle timer, any datapack) {
    DataPack dp = view_as<DataPack>(datapack);
    dp.Reset();
    
    DiscordBot bot = dp.ReadCell();
    
    char endpoint[256];
    dp.ReadString(endpoint, sizeof(endpoint));
    
    char route[128];
    dp.ReadString(route, sizeof(route));
    
    HTTPRequestCallback callback = dp.ReadCell();
    any data = dp.ReadCell();
    
    delete dp;
    
    SendDiscordGet(bot, endpoint, route, callback, data);
    return Plugin_Stop;
}

// ==========================================
// SEND MESSAGE
// ==========================================
public void Native_DiscordBot_SendMessage(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    DiscordChannel channel = GetNativeCell(2);
    char message[2048]; GetNativeString(3, message, sizeof(message));
    Function fCallback = GetNativeCell(4);
    any data = GetNativeCell(5);
    
    char channelID[32]; channel.GetID(channelID, sizeof(channelID));
    SendMessageStart(bot, channelID, message, plugin, fCallback, data);
}

public void Native_DiscordBot_SendMessageToChannel(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char channelID[32]; GetNativeString(2, channelID, sizeof(channelID));
    char message[2048]; GetNativeString(3, message, sizeof(message));
    Function fCallback = GetNativeCell(4);
    any data = GetNativeCell(5);
    SendMessageStart(bot, channelID, message, plugin, fCallback, data);
}

public void Native_DiscordChannel_SendMessage(Handle plugin, int numParams) {
    DiscordChannel channel = GetNativeCell(1);
    DiscordBot bot = GetNativeCell(2);
    char message[2048];
    GetNativeString(3, message, sizeof(message));
    Function fCallback = GetNativeCell(4);
    any data = GetNativeCell(5);
    
    char channelID[32];
    channel.GetID(channelID, sizeof(channelID));
    SendMessageStart(bot, channelID, message, plugin, fCallback, data);
}

static DataPack PackSend(DiscordBot bot, const char[] channelID, const char[] message,
        Handle plugin, Function fCallback, any data, int retries) {
    DataPack dp = new DataPack();
    dp.WriteCell(retries);
    dp.WriteCell(bot);
    dp.WriteString(channelID);
    dp.WriteString(message);
    dp.WriteCell(plugin);
    dp.WriteFunction(fCallback);
    dp.WriteCell(data);
    return dp;
}

static void DoSend(DataPack dp) {
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channelID[32]; dp.ReadString(channelID, sizeof(channelID));
    char message[2048]; dp.ReadString(message, sizeof(message));

    char url[256];
    FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages", channelID);
    HTTPRequest request = new HTTPRequest(url);
    BuildAuthHeader(request, bot);

    JSONObject body = new JSONObject();
    body.SetString("content", message);
    request.Post(body, OnSendMessageComplete, dp);
    delete body;
}

static void SendMessageStart(DiscordBot bot, const char[] channelID, const char[] message,
        Handle plugin, Function fCallback, any data) {
    DataPack dp = PackSend(bot, channelID, message, plugin, fCallback, data, 0);

    char route[64];
    FormatEx(route, sizeof(route), "channels/%s/messages", channelID);

    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, RetrySendMessage, dp);
        return;
    }
    DoSend(dp);
}

public Action RetrySendMessage(Handle timer, any datapack) {
    DoSend(view_as<DataPack>(datapack));
    return Plugin_Stop;
}

public void OnSendMessageComplete(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channelID[32]; dp.ReadString(channelID, sizeof(channelID));
    char message[2048]; dp.ReadString(message, sizeof(message));
    Handle plugin = dp.ReadCell();
    Function func = dp.ReadFunction();
    any pluginData = dp.ReadCell();
    delete dp;

    char route[64];
    FormatEx(route, sizeof(route), "channels/%s/messages", channelID);
    UpdateRateLimits(response, route);

    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries < 5) {
            float delay = 2.0 * (retries + 1);
            char ra[16];
            if (response.GetHeader("Retry-After", ra, sizeof(ra))) {
                float v = StringToFloat(ra);
                if (v > delay) delay = v;
            }
            CreateTimer(delay, RetrySendMessage,
                PackSend(bot, channelID, message, plugin, func, pluginData, retries + 1));
        }
        return;
    }

    if (response.Status != HTTPStatus_OK && response.Status != HTTPStatus_Created) {
        //LogError("[DISCORD] Success");
        return;
    }

    if (func != INVALID_FUNCTION && IsValidHandle(plugin)) {
        JSON msg = response.Data;
        Handle fForward = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_Cell, Param_Cell);
        AddToForward(fForward, plugin, func);
        Call_StartForward(fForward);
        Call_PushCell(bot);
        Call_PushString(channelID);
        Call_PushCell(msg);
        Call_PushCell(pluginData);
        Call_Finish();
        delete fForward;
        delete msg;
    }
}

public void Native_DiscordBot_StartTimer(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    DiscordChannel channel = GetNativeCell(2);
    Function func = GetNativeCell(3);
    
    JSONObject hObj = new JSONObject();
    hObj.Set("bot", view_as<JSON>(bot));
    hObj.Set("channel", view_as<JSON>(channel));
    
    Handle fwd = CreateForward(ET_Ignore, Param_Cell, Param_Cell, Param_Cell);
    AddToForward(fwd, plugin, func);
    
    hObj.SetInt("callback", view_as<int>(fwd));
    
    GetMessages(hObj);
}

public void GetMessages(Handle hObject) {
    JSONObject hObj = view_as<JSONObject>(hObject);

    JSON channelJson = hObj.Get("channel");
    DiscordChannel channel = view_as<DiscordChannel>(channelJson);

    char channelID[32], lastMessage[64];
    lastMessage[0] = '\0';
    channel.GetID(channelID, sizeof(channelID));
    channel.GetLastMessageID(lastMessage, sizeof(lastMessage));
    delete channelJson;
    
    bool baseline = (lastMessage[0] == '\0');
    hObj.SetBool("baseline", baseline);

    char url[256];
    if (!baseline)
        FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages?limit=100&after=%s", channelID, lastMessage);
    else
        FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages?limit=1", channelID);

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s", channelID);

    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, GetMessagesDelayed, hObject);
        return;
    }

    HTTPRequest request = new HTTPRequest(url);

    JSON botJson = hObj.Get("bot");
    if (botJson != null) {
        BuildAuthHeader(request, view_as<DiscordBot>(botJson));
        delete botJson;
    }

    request.Get(OnGetMessageCallback, hObject);
}

public Action GetMessagesDelayed(Handle timer, any data) {
    GetMessages(view_as<Handle>(data));
    return Plugin_Stop;
}

public void OnGetMessageCallback(HTTPResponse response, any value) {
    JSONObject hObj = view_as<JSONObject>(value);

    JSON botJson = hObj.Get("bot");
    JSON channelJson = hObj.Get("channel");
    DiscordBot Bot = view_as<DiscordBot>(botJson);
    DiscordChannel channel = view_as<DiscordChannel>(channelJson);
    Handle fwd = view_as<Handle>(hObj.GetInt("callback"));

    bool active = (fwd != null
        && GetForwardFunctionCount(fwd) > 0
        && Bot.IsListeningToChannel(channel));
    float interval = Bot.MessageCheckInterval;
    
    char channelID[32], route[128];
    channel.GetID(channelID, sizeof(channelID));
    FormatEx(route, sizeof(route), "channels/%s", channelID);
    UpdateRateLimits(response, route);

    delete botJson;
    delete channelJson;

    if (!active) {
        delete fwd;
        delete hObj;
        return;
    }

    CreateTimer(interval, CheckMessageTimer, hObj);

    if (response.Status != HTTPStatus_OK) {
        return;
    }

    JSON data = response.Data;
    if (data == null) {
        return;
    }
    JSONArray hJson = view_as<JSONArray>(data);

    botJson = hObj.Get("bot");
    channelJson = hObj.Get("channel");
    Bot = view_as<DiscordBot>(botJson);
    channel = view_as<DiscordChannel>(channelJson);

    for (int i = hJson.Length - 1; i >= 0; i--) {
        JSONObject hObject = view_as<JSONObject>(hJson.Get(i));

        hObject.GetString("channel_id", channelID, sizeof(channelID));

        if (!Bot.IsListeningToChannelID(channelID)) {
            delete hObject;
            continue;
        }

        char id[32];
        hObject.GetString("id", id, sizeof(id));

        if (i == 0) {
            channel.SetLastMessageID(id);
        }
        
        if (JsonObjectGetBool(hObj, "baseline")) {
            delete hObject;
            continue;
        }

        Call_StartForward(fwd);
        Call_PushCell(Bot);
        Call_PushCell(channel);
        Call_PushCell(view_as<DiscordMessage>(hObject));
        Call_Finish();

        delete hObject;
    }

    delete hJson;
    delete botJson;
    delete channelJson;
}

public int Native_DiscordWebHook_Send(Handle plugin, int numParams) {
    DiscordWebHook hook = GetNativeCell(1);
    SendWebHook(hook);
    return view_as<int>(hook);
}

public void SendWebHook(DiscordWebHook hook) {
    if (!JsonObjectGetBool(view_as<JSONObject>(hook), "__selfCopy", false)) {
        hook = view_as<DiscordWebHook>(JsonDeepCopy(view_as<JSONObject>(hook)));
        if (hook == null) return;
        view_as<JSONObject>(hook).SetBool("__selfCopy", true);
    }

    JSONObject hJson = view_as<JSONObject>(hook.Data);
    if (hJson == null) {
        delete hook;
        return;
    }
    view_as<JSONObject>(hook).Remove("__data");

    char url[256];
    hook.GetUrl(url, sizeof(url));

    if (hook.SlackMode) {
        if (StrContains(url, "/slack") == -1) {
            Format(url, sizeof(url), "%s/slack", url);
        }

        RenameJsonObject(hJson, "content", "text");
        RenameJsonObject(hJson, "embeds", "attachments");

        if (hJson.HasKey("attachments")) {
            JSONArray hAttachments = view_as<JSONArray>(hJson.Get("attachments"));
            for (int i = 0; i < hAttachments.Length; i++) {
                JSONObject hEmbed = view_as<JSONObject>(hAttachments.Get(i));
                if (hEmbed.HasKey("fields")) {
                    JSONArray hFields = view_as<JSONArray>(hEmbed.Get("fields"));
                    for (int j = 0; j < hFields.Length; j++) {
                        JSONObject hField = view_as<JSONObject>(hFields.Get(j));
                        RenameJsonObject(hField, "name", "title");
                        RenameJsonObject(hField, "inline", "short");
                        delete hField;
                    }
                    delete hFields;
                }
                delete hEmbed;
            }
            delete hAttachments;
        }
    }

    HTTPRequest request = new HTTPRequest(url);
    request.Post(hJson, OnWebHookComplete, hook);
    delete hJson;
}

public void OnWebHookComplete(HTTPResponse response, any value) {
    delete view_as<DiscordWebHook>(value);

    if (response.Status != HTTPStatus_OK && response.Status != HTTPStatus_NoContent) {
        //LogError("[DISCORD] Webhook request failed with status %d", response.Status);
    }
}

public void Native_DiscordBot_GetGuildChannels(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char guild[32];
    GetNativeString(2, guild, sizeof(guild));
    Function fCallback = GetNativeCell(3);
    Function fCallbackAll = GetNativeCell(4);
    any data = GetNativeCell(5);
    
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(guild);
    dp.WriteCell(plugin);
    dp.WriteFunction(fCallback);
    dp.WriteFunction(fCallbackAll);
    dp.WriteCell(data);
    
    GetGuildChannelsSendRequest(bot, guild, dp);
}

static void GetGuildChannelsSendRequest(DiscordBot bot, char[] guild, DataPack dp) {
    char route[64];
    FormatEx(route, sizeof(route), "guilds/%s/channels", guild);
    
    if(!CheckRateLimit(route)) {
        CreateTimer(1.0, GetGuildChannelsDelayed, dp);
        return;
    }
    
    char url[256];
    FormatEx(url, sizeof(url), "https://discord.com/api/guilds/%s/channels", guild);
    
    HTTPRequest request = new HTTPRequest(url);
    if(request == null) {
        CreateTimer(2.0, GetGuildChannelsDelayed, dp);
        return;
    }
    if(bot != null) BuildAuthHeader(request, bot);
    request.Timeout = 30;
    
    request.Get(GetGuildChannelsCallback, dp);
}

public Action GetGuildChannelsDelayed(Handle timer, any data) {
    DataPack dp = view_as<DataPack>(data);
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char guild[32];
    dp.ReadString(guild, sizeof(guild));
    GetGuildChannelsSendRequest(bot, guild, dp);
    return Plugin_Stop;
}

public void GetGuildChannelsCallback(HTTPResponse response, any value) {
	DataPack dp = view_as<DataPack>(value);
	dp.Reset();
	int retries = dp.ReadCell();
	DiscordBot bot = dp.ReadCell();
	char guild[32];
	dp.ReadString(guild, sizeof(guild));
	Handle plugin = dp.ReadCell();
	Function func = dp.ReadFunction();
	Function funcAll = dp.ReadFunction();
	any pluginData = dp.ReadCell();
	
	char route[64];
	FormatEx(route, sizeof(route), "guilds/%s/channels", guild);
	UpdateRateLimits(response, route);
	
	if (response.Status == HTTPStatus_TooManyRequests
	|| response.Status == HTTPStatus_InternalServerError) {
		if (retries >= 5) {
			delete dp;
			return;
		}
		float delay = 2.0 * (retries + 1);
		char ra[16];
		if (response.GetHeader("Retry-After", ra, sizeof(ra))) {
			float v = StringToFloat(ra);
			if (v > delay) delay = v;
		}
		dp.Reset();
		dp.WriteCell(retries + 1);
		CreateTimer(delay, GetGuildChannelsDelayed, dp);
		return;
	}
	
	if (response.Status != HTTPStatus_OK || !IsValidHandle(plugin)) {
		delete dp;
		return;
	}
	
	JSON data = response.Data;
	if (data == null) {
		delete dp;
		return;
	}
	
	JSONArray hJson = view_as<JSONArray>(data);
	
	Handle fForward = INVALID_HANDLE;
	Handle fForwardAll = INVALID_HANDLE;
	if(func != INVALID_FUNCTION) {
		fForward = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_Cell, Param_Cell);
		AddToForward(fForward, plugin, func);
	}
	if(funcAll != INVALID_FUNCTION) {
		fForwardAll = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_Cell, Param_Cell);
		AddToForward(fForwardAll, plugin, funcAll);
	}
	
	ArrayList alChannels = null;
	if(funcAll != INVALID_FUNCTION) alChannels = new ArrayList();
	
	for(int i = 0; i < hJson.Length; i++) {
		JSONObject hObject = view_as<JSONObject>(hJson.Get(i));
		DiscordChannel Channel = view_as<DiscordChannel>(hObject);
		
		if(fForward != INVALID_HANDLE) {
			Call_StartForward(fForward);
			Call_PushCell(bot);
			Call_PushString(guild);
			Call_PushCell(Channel);
			Call_PushCell(pluginData);
			Call_Finish();
		}
		
		if(fForwardAll != INVALID_HANDLE) {
			alChannels.Push(Channel);
		} else {
			delete Channel;
		}
	}
	
	if(fForwardAll != INVALID_HANDLE) {
		Call_StartForward(fForwardAll);
		Call_PushCell(bot);
		Call_PushString(guild);
		Call_PushCell(alChannels);
		Call_PushCell(pluginData);
		Call_Finish();
		
		for(int i = 0; i < alChannels.Length; i++) {
			Handle hChannel = view_as<Handle>(alChannels.Get(i));
			delete hChannel;
		}
		delete alChannels;
		delete fForwardAll;
	}
	
	if(fForward != INVALID_HANDLE) delete fForward;
	delete hJson;
	delete dp;
}

stock float GetRetryDelay(HTTPResponse response, int retries) {
    float delay = 2.0 * (retries + 1);
    char ra[16];
    if (response.GetHeader("Retry-After", ra, sizeof(ra))) {
        float v = StringToFloat(ra);
        if (v > delay) delay = v;
    }
    return delay;
}

public void Native_DiscordBot_GetGuildRoles(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char guild[32];
    GetNativeString(2, guild, sizeof(guild));
    Function fCallback = GetNativeCell(3);
    any data = GetNativeCell(4);

    Handle fwd = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_Cell, Param_Cell);
    AddToForward(fwd, plugin, fCallback);

    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(guild);
    dp.WriteCell(fwd);
    dp.WriteCell(data);

    GetGuildRolesSend(dp);
}

static void GetGuildRolesSend(DataPack dp) {
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char guild[32];
    dp.ReadString(guild, sizeof(guild));

    char endpoint[64];
    FormatEx(endpoint, sizeof(endpoint), "guilds/%s/roles", guild);
    SendDiscordGet(bot, endpoint, endpoint, OnGetGuildRolesComplete, dp);
}

public Action GetGuildRolesRetry(Handle timer, any datapack) {
    GetGuildRolesSend(view_as<DataPack>(datapack));
    return Plugin_Stop;
}

public void OnGetGuildRolesComplete(HTTPResponse response, any datapack) {
    DataPack dp = view_as<DataPack>(datapack);
    dp.Reset();
    int retries = dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char guild[32];
    dp.ReadString(guild, sizeof(guild));
    Handle fwd = dp.ReadCell();
    any data1 = dp.ReadCell();

    char route[64];
    FormatEx(route, sizeof(route), "guilds/%s/roles", guild);
    UpdateRateLimits(response, route);

    if ((response.Status == HTTPStatus_TooManyRequests
      || response.Status == HTTPStatus_InternalServerError) && retries < 5) {
        dp.Reset();
        dp.WriteCell(retries + 1);
        CreateTimer(GetRetryDelay(response, retries), GetGuildRolesRetry, dp);
        return;
    }

    if (response.Status != HTTPStatus_OK) {
        LogError("[DISCORD] GetGuildRoles %s: Status %d", guild, view_as<int>(response.Status));
        delete dp;
        delete fwd;
        return;
    }

    JSON data = response.Data;
    if (data != null && fwd != null) {
        Call_StartForward(fwd);
        Call_PushCell(bot);
        Call_PushString(guild);
        Call_PushCell(view_as<RoleList>(data));
        Call_PushCell(data1);
        Call_Finish();
    }

    delete data;
    delete fwd;
    delete dp;
}

// ==========================================
// MISSING HELPERS & TIMERS
// ==========================================
public Action CheckMessageTimer(Handle timer, any data) {
    GetMessages(view_as<Handle>(data));
    return Plugin_Stop;
}

public Action SendGetMembers(Handle timer, any data) {
    GetMembers(view_as<JSONObject>(data));
    return Plugin_Stop;
}

stock Handle JsonDeepCopy(JSONObject obj) {
    char buffer[8192];
    if(obj.ToString(buffer, sizeof(buffer))) {
        return JSONObject.FromString(buffer);
    }
    return null;
}

// ==========================================
// MISSING NATIVES (User & Message wrappers)
// ==========================================
public int Native_DiscordBot_Token_Get(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char buffer[196];
    view_as<JSONObject>(bot).GetString("token", buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3));
    return 0;
}

public int Native_DiscordUser_GetID(Handle plugin, int numParams) {
    DiscordUser user = GetNativeCell(1);
    char buffer[32]; user.GetID(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordUser_GetUsername(Handle plugin, int numParams) {
    DiscordUser user = GetNativeCell(1);
    char buffer[32]; user.GetUsername(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordUser_GetDiscriminator(Handle plugin, int numParams) {
    DiscordUser user = GetNativeCell(1);
    char buffer[16]; user.GetDiscriminator(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordUser_GetAvatar(Handle plugin, int numParams) {
    DiscordUser user = GetNativeCell(1);
    char buffer[128]; user.GetAvatar(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordUser_IsVerified(Handle plugin, int numParams) {
    Handle hUser = GetNativeCell(1);
    return hUser != null && view_as<DiscordUser>(hUser).IsVerified() ? 1 : 0;
}
public int Native_DiscordUser_GetEmail(Handle plugin, int numParams) {
    DiscordUser user = GetNativeCell(1);
    char buffer[128]; user.GetEmail(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordUser_IsBot(Handle plugin, int numParams) {
    Handle hUser = GetNativeCell(1);
    return hUser != null && view_as<DiscordUser>(hUser).IsBot() ? 1 : 0;
}
public int Native_DiscordMessage_GetID(Handle plugin, int numParams) {
    DiscordMessage msg = GetNativeCell(1);
    char buffer[32]; msg.GetID(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordMessage_IsPinned(Handle plugin, int numParams) {
    Handle hMsg = GetNativeCell(1);
    return hMsg != null && view_as<DiscordMessage>(hMsg).IsPinned() ? 1 : 0;
}
public int Native_DiscordMessage_GetAuthor(Handle plugin, int numParams) {
    return view_as<int>(view_as<DiscordMessage>(GetNativeCell(1)).GetAuthor());
}
public int Native_DiscordMessage_GetContent(Handle plugin, int numParams) {
    DiscordMessage msg = GetNativeCell(1);
    char buffer[2048]; msg.GetContent(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}
public int Native_DiscordMessage_GetChannelID(Handle plugin, int numParams) {
    DiscordMessage msg = GetNativeCell(1);
    char buffer[32]; msg.GetChannelID(buffer, sizeof(buffer));
    SetNativeString(2, buffer, GetNativeCell(3)); return 0;
}

// ==========================================
// GUILDS & MEMBERS (RipExt Port)
// ==========================================
public void Native_DiscordBot_GetGuilds(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    Function fCallback = GetNativeCell(2);
    Function fCallbackAll = GetNativeCell(3);
    any data = GetNativeCell(4);
    
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot); dp.WriteCell(plugin);
    dp.WriteFunction(fCallback); dp.WriteFunction(fCallbackAll); dp.WriteCell(data);
    GetGuildsSendRequest(bot, dp);
}

static void GetGuildsSendRequest(DiscordBot bot, DataPack dp) {
    char url[256], route[64];
    FormatEx(url, sizeof(url), "https://discord.com/api/v10/users/@me/guilds");
    FormatEx(route, sizeof(route), "users/@me/guilds");
    
    if(!CheckRateLimit(route)) { CreateTimer(1.0, GetGuildsDelayed, dp); return; }
    
    HTTPRequest request = new HTTPRequest(url);
    if(request == null) { CreateTimer(2.0, GetGuildsDelayed, dp); return; }
    
    BuildAuthHeader(request, bot);
    request.Timeout = 30;
    request.Get(GetGuildsCallback, dp);
}

public Action GetGuildsDelayed(Handle timer, any data) {
    DataPack dp = view_as<DataPack>(data);
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    GetGuildsSendRequest(bot, dp);
    return Plugin_Stop;
}

public void GetGuildsCallback(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    Handle plugin = dp.ReadCell();
    Function func = dp.ReadFunction();
    Function funcAll = dp.ReadFunction();
    any pluginData = dp.ReadCell();
    
    char route[64]; 
    FormatEx(route, sizeof(route), "users/@me/guilds");
    UpdateRateLimits(response, route);
    
    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries >= 5) {
            delete dp;
            return;
        }
        float delay = 2.0 * (retries + 1);
        char ra[16];
        if (response.GetHeader("Retry-After", ra, sizeof(ra))) {
            float v = StringToFloat(ra);
            if (v > delay) delay = v;
        }
        dp.Reset();
        dp.WriteCell(retries + 1);
        CreateTimer(delay, GetGuildsDelayed, dp);
        return;
    }
    
    if (response.Status != HTTPStatus_OK) {
        delete dp;
        return;
    }
    
    JSON data = response.Data;
    if(data == null) { 
        delete dp; 
        return; 
    }
    
    JSONArray hJson = view_as<JSONArray>(data);
    Handle fForward = INVALID_HANDLE, fForwardAll = INVALID_HANDLE;
    
    if(func != INVALID_FUNCTION) {
        fForward = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_String, Param_String, Param_Cell, Param_String, Param_Cell);
        AddToForward(fForward, plugin, func);
    }
    
    ArrayList alId = null, alName = null, alIcon = null, alOwner = null, alPermissions = null;
    if(funcAll != INVALID_FUNCTION) {
        fForwardAll = CreateForward(ET_Ignore, Param_Cell, Param_Cell, Param_Cell, Param_Cell, Param_Cell, Param_Cell, Param_Cell);
        AddToForward(fForwardAll, plugin, funcAll);
        alId = new ArrayList(ByteCountToCells(32));
        alName = new ArrayList(ByteCountToCells(64));
        alIcon = new ArrayList(ByteCountToCells(128));
        alOwner = new ArrayList();
        alPermissions = new ArrayList(ByteCountToCells(24));
    }
    
    for(int i = 0; i < hJson.Length; i++) {
        JSONObject hObject = view_as<JSONObject>(hJson.Get(i));
        char id[32], name[64], icon[128], perms[24];
        id[0] = name[0] = icon[0] = perms[0] = '\0';
        hObject.GetString("id", id, sizeof(id));
        hObject.GetString("name", name, sizeof(name));
        hObject.GetString("icon", icon, sizeof(icon));
        
        perms[0] = '\0';
        hObject.GetString("permissions", perms, sizeof(perms));
        if (perms[0] == '\0') {
            hObject.GetInt64("permissions", perms, sizeof(perms));
        }
        
       // LogMessage("[DISCORD] %s: perms='%s' low32=%d hasNew=%d", name, perms, PermissionsLow32(perms), hObject.HasKey("permissions_new"));
        
        if(fForward != INVALID_HANDLE) {
            Call_StartForward(fForward);
            Call_PushCell(bot); Call_PushString(id); Call_PushString(name); Call_PushString(icon);
            Call_PushCell(hObject.GetBool("owner")); Call_PushString(perms); Call_PushCell(pluginData);
            Call_Finish();
        }
        if(fForwardAll != INVALID_HANDLE) {
            alId.PushString(id); alName.PushString(name); alIcon.PushString(icon);
            alOwner.Push(hObject.GetBool("owner")); alPermissions.PushString(perms);
        }
        delete hObject;
    }
    
    if(fForwardAll != INVALID_HANDLE) {
        Call_StartForward(fForwardAll);
        Call_PushCell(bot); Call_PushCell(alId); Call_PushCell(alName); Call_PushCell(alIcon);
        Call_PushCell(alOwner); Call_PushCell(alPermissions); Call_PushCell(pluginData);
        Call_Finish();
        delete alId; delete alName; delete alIcon; delete alOwner; delete alPermissions; delete fForwardAll;
    }
    if(fForward != INVALID_HANDLE) {
        delete fForward;
    }
    
    delete hJson;
    delete dp;
}

public void Native_DiscordBot_GetGuildMembers(Handle plugin, int numParams) {
    _GetGuildMembersHelper(plugin, numParams, false);
}

public void Native_DiscordBot_GetGuildMembersAll(Handle plugin, int numParams) {
    _GetGuildMembersHelper(plugin, numParams, true);
}

static void _GetGuildMembersHelper(Handle plugin, int numParams, bool autoPaginate) {
    #pragma unused numParams 
    
    DiscordBot bot = GetNativeCell(1);
    
    char guild[32], afterID[32];
    GetNativeString(2, guild, sizeof(guild));
    
    Function fCallback = GetNativeCell(3);
    int limit = GetNativeCell(4);
    if (limit < 1) limit = 1;
    if (limit > 1000) limit = 1000;
    
    GetNativeString(5, afterID, sizeof(afterID));
    
    JSONObject hData = new JSONObject();
    hData.Set("bot", view_as<JSON>(bot));
    hData.SetString("guild", guild);
    hData.SetInt("limit", limit);
    hData.SetString("afterID", afterID);
    hData.SetBool("autoPaginate", autoPaginate);
    
    Handle fwd = CreateForward(ET_Ignore, Param_Cell, Param_String, Param_Cell);
    AddToForward(fwd, plugin, fCallback);
    hData.SetInt("callback", view_as<int>(fwd));
    
    GetMembers(hData);
}

static void GetMembers(JSONObject hData) {
    char guild[32], afterID[32];
    hData.GetString("guild", guild, sizeof(guild));
    int limit = hData.GetInt("limit");
    hData.GetString("afterID", afterID, sizeof(afterID));

    char url[256], route[128];
    if (StrEqual(afterID, ""))
        FormatEx(url, sizeof(url), "https://discord.com/api/guilds/%s/members?limit=%i", guild, limit);
    else
        FormatEx(url, sizeof(url), "https://discord.com/api/guilds/%s/members?limit=%i&after=%s", guild, limit, afterID);
    FormatEx(route, sizeof(route), "guilds/%s/members", guild);

    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, SendGetMembers, hData);
        return;
    }

    HTTPRequest request = new HTTPRequest(url);

    JSON botJson = hData.Get("bot");
    BuildAuthHeader(request, view_as<DiscordBot>(botJson));
    delete botJson;

    request.Get(OnGetMembersCallback, hData);
}

public void OnGetMembersCallback(HTTPResponse response, any value) {
    JSONObject hData = view_as<JSONObject>(value);
    Handle fwd = view_as<Handle>(hData.GetInt("callback"));

    char guild[32];
    hData.GetString("guild", guild, sizeof(guild));

    char route[128];
    FormatEx(route, sizeof(route), "guilds/%s/members", guild);
    UpdateRateLimits(response, route);
    
    if (response.Status != HTTPStatus_OK) {
        if (response.Status == HTTPStatus_TooManyRequests
         || response.Status == HTTPStatus_InternalServerError) {
            int retries = JsonObjectGetInt(hData, "retries");
            if (retries >= 5) {
                delete hData;
                delete fwd;
                return;
            }
            hData.SetInt("retries", retries + 1);
            
            float delay = 2.0 * (retries + 1);
            char retryAfter[16];
            if (response.GetHeader("Retry-After", retryAfter, sizeof(retryAfter))) {
                float ra = StringToFloat(retryAfter);
                if (ra > delay) delay = ra;
            }
            CreateTimer(delay, SendGetMembers, hData);
            return;
        }
        
        delete hData;
        delete fwd;
        return;
    }

    hData.SetInt("retries", 0); 

    JSON data = response.Data;
    if (data == null) {
        delete hData;
        delete fwd;
        return;
    }

    if (fwd != null) {
        JSON botJson = hData.Get("bot");
        Call_StartForward(fwd);
        Call_PushCell(view_as<DiscordBot>(botJson));
        Call_PushString(guild);
        Call_PushCell(data);
        Call_Finish();
        delete botJson;
    }

    bool more = false;

    if (hData.GetBool("autoPaginate")) {
        JSONArray hJson = view_as<JSONArray>(data);
        int size = hJson.Length;

        if (size > 0 && size >= hData.GetInt("limit")) {
            char lastID[32];
            lastID[0] = '\0';

            JSONObject hLast = view_as<JSONObject>(hJson.Get(size - 1));
            if (hLast.HasKey("user")) {
                JSONObject userObj = view_as<JSONObject>(hLast.Get("user"));
                userObj.GetString("id", lastID, sizeof(lastID));
                delete userObj;
            }
            delete hLast;

            if (lastID[0] != '\0') {
                hData.SetString("afterID", lastID);
                more = true;
            }
        }
    }

    delete data;

    if (more) {
        GetMembers(hData);
        return;
    }

    delete hData;
    delete fwd;
}

// ==========================================
// STUBS FOR DELETE / REACTION (Basic Implementation)
// ==========================================
public void Native_DiscordBot_DeleteMessageID(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char channel[32], message[64];
    GetNativeString(2, channel, sizeof(channel));
    GetNativeString(3, message, sizeof(message));
    Function fCallback = GetNativeCell(4);
    any data = GetNativeCell(5);
    
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(channel);
    dp.WriteString(message);
    dp.WriteCell(plugin);
    dp.WriteFunction(fCallback);
    dp.WriteCell(data);
    DeleteMessageDoRequest(bot, channel, message, dp);
}

public void Native_DiscordBot_DeleteMessage(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    DiscordChannel channel = GetNativeCell(2);
    DiscordMessage message = GetNativeCell(3);
    Function fCallback = GetNativeCell(4);
    any data = GetNativeCell(5);
    
    char chId[32], msgId[64];
    channel.GetID(chId, sizeof(chId));
    message.GetID(msgId, sizeof(msgId));
    
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(chId);
    dp.WriteString(msgId);
    dp.WriteCell(plugin);
    dp.WriteFunction(fCallback);
    dp.WriteCell(data);
    
    DeleteMessageDoRequest(bot, chId, msgId, dp);
}

static void DeleteMessageDoRequest(DiscordBot bot, const char[] channel, const char[] message, DataPack dp) {
    char url[256], route[128];
    FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages/%s", channel, message);
    FormatEx(route, sizeof(route), "channels/%s/messages/delete", channel);

    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, DeleteMessageDelayed, dp);
        return;
    }

    HTTPRequest request = new HTTPRequest(url);
    BuildAuthHeader(request, bot);
    request.Delete(OnDeleteMessageComplete, dp);
}

public Action DeleteMessageDelayed(Handle timer, any data) {
    DataPack dp = view_as<DataPack>(data);
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], message[64];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(message, sizeof(message));
    DeleteMessageDoRequest(bot, channel, message, dp);
    return Plugin_Stop;
}

public void OnDeleteMessageComplete(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], message[64];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(message, sizeof(message));
    Handle plugin = dp.ReadCell();
    Function func = dp.ReadFunction();
    any pluginData = dp.ReadCell();

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/delete", channel);
    UpdateRateLimits(response, route);

    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries >= 5) {
            delete dp;
            return;
        }
        float delay = 2.0 * (retries + 1);
        char ra[16];
        if (response.GetHeader("Retry-After", ra, sizeof(ra))) {
            float v = StringToFloat(ra);
            if (v > delay) delay = v;
        }
        dp.Reset();
        dp.WriteCell(retries + 1);
        CreateTimer(delay, DeleteMessageDelayed, dp);
        return;
    }

    delete dp;

    if (response.Status != HTTPStatus_NoContent && response.Status != HTTPStatus_OK) {
        LogError("[DISCORD] DeleteMessage %s/%s: Status %d",
            channel, message, view_as<int>(response.Status));
        return;
    }

    if (func != INVALID_FUNCTION && IsValidHandle(plugin)) {
        Handle fForward = CreateForward(ET_Ignore, Param_Cell, Param_Cell);
        AddToForward(fForward, plugin, func);
        Call_StartForward(fForward);
        Call_PushCell(bot);
        Call_PushCell(pluginData);
        Call_Finish();
        delete fForward;
    }
}

public void Native_DiscordBot_AddReaction(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char channel[32];
    GetNativeString(2, channel, sizeof(channel));
    char msgid[64];
    GetNativeString(3, msgid, sizeof(msgid));
    char emoji[128];
    GetNativeString(4, emoji, sizeof(emoji));
    AddReaction(bot, channel, msgid, emoji);
}

public void AddReaction(DiscordBot bot, const char[] channel, const char[] messageid, const char[] emoji) {
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(channel);
    dp.WriteString(messageid);
    dp.WriteString(emoji);
    AddReactionDoRequest(dp);
}

static void AddReactionDoRequest(DataPack dp) {
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], messageid[64], emoji[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, AddReactionDelayed, dp);
        return;
    }

    char url[384];
    FormatEx(url, sizeof(url),
        "https://discord.com/api/channels/%s/messages/%s/reactions/%s/@me",
        channel, messageid, emoji);

    HTTPRequest request = new HTTPRequest(url);
    BuildAuthHeader(request, bot);

    JSONObject body = new JSONObject();
    request.Put(body, AddReactionCallback, dp);
    delete body;
}

public Action AddReactionDelayed(Handle timer, any data) {
    AddReactionDoRequest(view_as<DataPack>(data));
    return Plugin_Stop;
}

public void AddReactionCallback(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    dp.ReadCell();
    char channel[32], messageid[64], emoji[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    UpdateRateLimits(response, route);

    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries < 5) {
            dp.Reset();
            dp.WriteCell(retries + 1);
            CreateTimer(GetRetryDelay(response, retries), AddReactionDelayed, dp);
            return;
        }
    }

    if (response.Status != HTTPStatus_NoContent && response.Status != HTTPStatus_OK) {
        LogError("[DISCORD] AddReaction %s/%s: Status %d",
            channel, messageid, view_as<int>(response.Status));
    }
    delete dp;
}

public void Native_DiscordBot_DeleteReaction(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char channel[32], msgid[64], emoji[128], user[128];
    GetNativeString(2, channel, sizeof(channel));
    GetNativeString(3, msgid, sizeof(msgid));
    GetNativeString(4, emoji, sizeof(emoji));
    GetNativeString(5, user, sizeof(user));
    DeleteReaction(bot, channel, msgid, emoji, user);
}

public void DeleteReaction(DiscordBot bot, const char[] channel, const char[] messageid,
        const char[] emoji, const char[] userid) {
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(channel);
    dp.WriteString(messageid);
    dp.WriteString(emoji);
    dp.WriteString(userid);
    DeleteReactionDoRequest(dp);
}

static void DeleteReactionDoRequest(DataPack dp) {
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], messageid[64], emoji[128], userid[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));
    dp.ReadString(userid, sizeof(userid));

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, DeleteReactionDelayed, dp);
        return;
    }

    char url[384];
    if (StrEqual(userid, "@all"))
        FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages/%s/reactions/%s", channel, messageid, emoji);
    else
        FormatEx(url, sizeof(url), "https://discord.com/api/channels/%s/messages/%s/reactions/%s/%s", channel, messageid, emoji, userid);

    HTTPRequest request = new HTTPRequest(url);
    BuildAuthHeader(request, bot);
    request.Delete(DeleteReactionCallback, dp);
}

public Action DeleteReactionDelayed(Handle timer, any data) {
    DeleteReactionDoRequest(view_as<DataPack>(data));
    return Plugin_Stop;
}

public void DeleteReactionCallback(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    dp.ReadCell();
    char channel[32], messageid[64], emoji[128], userid[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));
    dp.ReadString(userid, sizeof(userid));

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    UpdateRateLimits(response, route);

    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries < 5) {
            dp.Reset();
            dp.WriteCell(retries + 1);
            CreateTimer(GetRetryDelay(response, retries), DeleteReactionDelayed, dp);
            return;
        }
    }

    if (response.Status != HTTPStatus_NoContent && response.Status != HTTPStatus_OK) {
        LogError("[DISCORD] DeleteReaction %s/%s: Status %d",
            channel, messageid, view_as<int>(response.Status));
    }
    delete dp;
}

public void Native_DiscordBot_GetReaction(Handle plugin, int numParams) {
    DiscordBot bot = GetNativeCell(1);
    char channel[32], msgid[64], emoji[128];
    GetNativeString(2, channel, sizeof(channel));
    GetNativeString(3, msgid, sizeof(msgid));
    GetNativeString(4, emoji, sizeof(emoji));
    Function fCallback = GetNativeCell(5);
    any data = GetNativeCell(6);
    
    Handle fForward = null;
    if(fCallback != INVALID_FUNCTION) {
        fForward = CreateForward(ET_Ignore, Param_Cell, Param_Cell, Param_String, Param_String, Param_String, Param_Cell);
        AddToForward(fForward, plugin, fCallback);
    }
    GetReaction(bot, channel, msgid, emoji, fForward, data);
}

public void GetReaction(DiscordBot bot, const char[] channel, const char[] messageid,
        const char[] emoji, Handle fForward, any data) {
    DataPack dp = new DataPack();
    dp.WriteCell(0);
    dp.WriteCell(bot);
    dp.WriteString(channel);
    dp.WriteString(messageid);
    dp.WriteString(emoji);
    dp.WriteCell(fForward);
    dp.WriteCell(data);
    GetReactionDoRequest(dp);
}

static void GetReactionDoRequest(DataPack dp) {
    dp.Reset();
    dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], messageid[64], emoji[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    if (!CheckRateLimit(route)) {
        CreateTimer(1.0, GetReactionDelayed, dp);
        return;
    }

    char url[384];
    FormatEx(url, sizeof(url),
        "https://discord.com/api/channels/%s/messages/%s/reactions/%s?limit=100",
        channel, messageid, emoji);

    HTTPRequest request = new HTTPRequest(url);
    BuildAuthHeader(request, bot);
    request.Get(GetReactionCallback, dp);
}

public Action GetReactionDelayed(Handle timer, any data) {
    GetReactionDoRequest(view_as<DataPack>(data));
    return Plugin_Stop;
}

public void GetReactionCallback(HTTPResponse response, any value) {
    DataPack dp = view_as<DataPack>(value);
    dp.Reset();
    int retries = dp.ReadCell();
    DiscordBot bot = dp.ReadCell();
    char channel[32], messageid[64], emoji[128];
    dp.ReadString(channel, sizeof(channel));
    dp.ReadString(messageid, sizeof(messageid));
    dp.ReadString(emoji, sizeof(emoji));
    Handle fForward = dp.ReadCell();
    any addData = dp.ReadCell();

    char route[128];
    FormatEx(route, sizeof(route), "channels/%s/messages/reactions", channel);
    UpdateRateLimits(response, route);

    if (response.Status == HTTPStatus_TooManyRequests
     || response.Status == HTTPStatus_InternalServerError) {
        if (retries < 5) {
            dp.Reset();
            dp.WriteCell(retries + 1);
            CreateTimer(GetRetryDelay(response, retries), GetReactionDelayed, dp);
            return;
        }
        delete dp;
        delete fForward;
        return;
    }

    delete dp;

    if (response.Status != HTTPStatus_OK) {
        delete fForward;
        return;
    }

    JSON data = response.Data;
    ArrayList alUsers = new ArrayList();

    if (data != null) {
        JSONArray hJson = view_as<JSONArray>(data);
        for (int i = 0; i < hJson.Length; i++) {
            alUsers.Push(hJson.Get(i));
        }
        delete hJson;
    }

    if (fForward != null) {
        Call_StartForward(fForward);
        Call_PushCell(bot);
        Call_PushCell(alUsers);
        Call_PushString(channel);
        Call_PushString(messageid);
        Call_PushString(emoji);
        Call_PushCell(addData);
        Call_Finish();
        delete fForward;
    }

    for (int i = 0; i < alUsers.Length; i++) {
        delete view_as<Handle>(alUsers.Get(i));
    }
    delete alUsers;
}
