.pragma library

// The colour an app is known by, for the light on the notification pocket. "" = no opinion.
var APPS = [
    [/claude/, "#D97757"], [/telegram/, "#2AABEE"], [/whats-?app/, "#25D366"], [/discord|vesktop/, "#7C88FF"],
    [/spotify/, "#1ED760"], [/signal/, "#5B8CFF"], [/slack/, "#ECB22E"], [/youtube/, "#FF5A4F"],
    [/gmail|mail|thunderbird/, "#6AA8FF"], [/firefox|zen/, "#FF9456"], [/steam/, "#66C0F4"], [/minecraft|cozybits/, "#7BC96F"]
];
function app(name, entry, summary) {
    var s = (String(name || "") + " " + String(entry || "")).toLowerCase();
    if (/^claude/i.test(String(summary || ""))) return "#D97757";     // agents notify through the terminal
    for (var i = 0; i < APPS.length; i++) if (APPS[i][0].test(s)) return APPS[i][1];
    return "";
}
