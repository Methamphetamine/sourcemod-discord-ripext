# sourcemod-discord
A rewritten version of the old [Deathknife](https://github.com/Deathknife/sourcemod-discord) Discord API for Sourcemod using [ripext](https://github.com/ErikMinekus/sm-ripext)  only. 
Also edited [log-ical](https://github.com/log-ical/sp-discordrelay) Discord Relay for new stuff.

# IMPORTANT
Before you are able to send messages, you have to create a websocket connection with the bot atleast once. Simply, do this:
just paste this https://pastebin.com/uZurXiv5 with your `<Bot Token>` into -> jsconsole: https://jsconsole.com/

## Installation
- Put discord.inc in your include folder
- Put discord_maps.cfg in your addons/sourcemod configs folder(to add any other custom maps edit this file similar to already there)
- Compile discord-api.sp and put it in your sourcemod/plugins folder

Optional examples:
- Compile discordrelay.sp and place in sourcemod/plugins
- Edit the created config discordrelay.cfg with all your discord server and channel ids and your `<Bot Token>` and `<Steam API Key>`, aslo last version able to edit bot names for channels


Bot Token can be obtained from:

https://discord.com/developers/applications/me

Create a new user and turn into bot account, reveal Token and copy.

## Features
- List all guilds
- List all Channels for guilds
- Send Messages to Channel
- Listen for messages for Channel
