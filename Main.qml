import QtQuick
import qs as Shell
import qs.sdk

PluginMain {
    id: root

    readonly property var names: ({ "claude": "Claude Code", "codex": "Codex", "antigravity": "Antigravity", "opencode": "OpenCode" })
    readonly property var programs: ({ "codex": "codex", "antigravity": "agy" })
    readonly property bool allowed: plugin !== null && plugin.permissions.has("exec")
    readonly property bool online: plugin !== null && plugin.permissions.has("network")
    readonly property string access: allowed + " " + online
    readonly property bool watched: faces > 0 || popupShown

    property var reports: ({})
    property int faces: 0
    property bool popupShown: false
    property int pending: 0
    property bool outdated: false
    property bool missing: false
    property double checked: 0

    readonly property var assistants: Object.keys(names).filter(id => reports[id] && reports[id].found).map(id => reports[id])
    readonly property var current: {
        const chosen = plugin ? plugin.setting("assistant", "") : "";
        return assistants.find(assistant => assistant.id === chosen) || assistants[0] || null;
    }
    readonly property bool loading: Object.keys(reports).length < Object.keys(names).length
    readonly property var notice: {
        if (!plugin) return { "title": "", "text": "" };
        if (!allowed) return { "title": plugin.t("blocked", "Permission needed"), "text": plugin.t("blocked_text", "Allow this plugin to run programs in its settings, so it can read what your assistants used") };
        if (missing) return { "title": plugin.t("no_python", "Python not found"), "text": plugin.t("no_python_text", "Install python3 to use this plugin") };
        if (loading) return { "title": plugin.t("loading", "Reading usage"), "text": "" };
        return { "title": plugin.t("none", "No assistant found"), "text": plugin.t("none_text", "Use Claude Code, Codex, Antigravity or OpenCode once and it shows up here") };
    }

    function refresh() {
        if (!allowed) return;
        if (pending > 0) {
            outdated = true;
            return;
        }
        outdated = false;
        missing = false;
        checked = Date.now();
        for (const id in names) {
            pending++;
            plugin.exec(["python3", "-I", plugin.path + "/usage.py", id, plugin.cacheDir].concat(online ? [] : ["--offline"]), (code, out, err) => {
                pending--;
                if (allowed) store(id, code, out, err);
                if (pending === 0 && outdated) refresh();
            });
        }
    }

    function store(id, code, out, err) {
        if (code === -1) {
            missing = true;
            return;
        }
        let report = { "found": false };
        if (err.trim() !== "") plugin.log.warn(id + ": " + err.trim());
        if (code === 0) {
            report = JSON.parse(out);
        } else {
            if (reports[id]) report = Object.assign({}, reports[id], { "problem": "failed" });
        }
        if (report.found) {
            const last = report.days[report.days.length - 1];
            report.id = id;
            report.name = names[id];
            report.today = total(last);
        }
        reports = Object.assign({}, reports, { [id]: report });
    }

    function total(day) {
        return day.input + day.output + day.cached;
    }

    function summary(assistant) {
        if (assistant.plan !== "") return plugin.t("plan", "{name} plan").replace("{name}", assistant.plan);
        return plugin.t("tokens_today", "{n} tokens today").replace("{n}", compact(assistant.today));
    }

    function paid(assistant) {
        return assistant.problem === "" && assistant.limits.length === 0 && assistant.spent > 0;
    }

    function money(dollars) {
        return "≈ $" + Math.max(0.01, dollars).toFixed(2);
    }

    function peak(assistant) {
        return assistant.limits.filter(limit => limit.name === "").reduce((most, limit) => Math.max(most, limit.used), -1);
    }

    function levelColor(used, normal) {
        return used >= 90 ? plugin.theme.red : (used >= 75 ? plugin.theme.peach : normal);
    }

    function compact(count) {
        for (const [size, unit] of [[1e9, "B"], [1e6, "M"], [1e3, "K"]]) {
            if (count >= size * 0.9995) return (count / size).toFixed(count < size * 100 ? 1 : 0).replace(/\.0$/, "") + unit;
        }
        return String(count);
    }

    function modelName(id) {
        if (id === "") return plugin.t("unknown_model", "Unknown model");
        const words = id.replace(/^.*\//, "").replace(/\[.*\]$/, "").replace(/[-@]\d{8}$/, "").replace(/(\d)-(?=\d)/g, "$1.").split("-");
        return words.map(word => /^(gpt|glm)$/i.test(word) ? word.toUpperCase() : word.charAt(0).toUpperCase() + word.slice(1)).join(" ");
    }

    function limitName(limit) {
        if (limit.name !== "") return limit.name + (limit.minutes > 0 ? " · " + shortSpan(limit.minutes) : "");
        if (limit.spending) return plugin.t("spend_limit", "Spend limit");
        if (limit.minutes >= 40000) return plugin.t("monthly_limit", "Monthly limit");
        if (limit.minutes >= 10000) return plugin.t("weekly_limit", "Weekly limit");
        if (limit.minutes > 0) return plugin.t("hour_limit", "{n}-hour limit").replace("{n}", Math.round(limit.minutes / 60));
        return plugin.t("limit", "Limit");
    }

    function shortSpan(minutes) {
        if (minutes <= 0) return "";
        const hours = Math.round(minutes / 60);
        return hours < 24 ? hours + unit("hours", "h") : Math.round(hours / 24) + unit("days", "d");
    }

    function unit(key, fallback) {
        return Shell.I18n.t("widgets.uptime." + key, fallback);
    }

    function resetText(limit) {
        if (limit.resets === 0) return "";
        const minutes = Math.max(1, Math.ceil((limit.resets * 1000 - Shell.DateTime.minuteEpochMs) / 60000));
        const hours = Math.floor(minutes / 60);
        const days = Math.floor(hours / 24);
        const parts = days > 0 ? [days + " " + unit("days", "d"), hours % 24 + " " + unit("hours", "h")]
            : (hours > 0 ? [hours + " " + unit("hours", "h"), minutes % 60 + " " + unit("minutes", "min")] : [minutes + " " + unit("minutes", "min")]);
        return plugin.t("resets_in", "Resets in {time}").replace("{time}", parts.join(" "));
    }

    function problemText(assistant) {
        const texts = {
            "signed_out": plugin.t("signed_out", "Sign in to {name} to see its limits"),
            "expired": plugin.t("expired", "Open {name} to renew its sign-in"),
            "offline": plugin.t("offline", "No connection"),
            "failed": plugin.t("failed", "The limits could not be read"),
            "no_program": plugin.t("no_program", "Install the {program} command to see its limits"),
            "no_network": plugin.t("no_network", "Allow internet access in the settings of this plugin to see limits")
        };
        if (assistant.problem === "") return assistant.limits.length === 0 && !paid(assistant) ? plugin.t("no_limits", "No plan limits") : "";
        const text = texts[assistant.problem].replace("{name}", assistant.name).replace("{program}", programs[assistant.id]);
        if (assistant.limits.length === 0) return text;
        const moment = new Date(assistant.checked * 1000);
        const day = moment.toDateString() === new Date().toDateString() ? "" : "d MMM, ";
        const time = moment.toLocaleString(Qt.locale(Shell.I18n.qtLocaleName), day + (Shell.DateTime.is12Hour ? "h:mm AP" : "HH:mm"));
        return text + " · " + plugin.t("as_of", "As of {time}").replace("{time}", time);
    }

    onAccessChanged: {
        if (!allowed) reports = {};
        else if (watched) refresh();
    }
    onPopupShownChanged: if (popupShown && Date.now() - checked > 60000) refresh()

    Timer {
        interval: 300000
        running: root.allowed && root.watched
        repeat: true
        triggeredOnStart: true
        onTriggered: if (Date.now() - root.checked > 60000) root.refresh()
    }

    Ipc {
        function refresh() {
            root.refresh();
        }

        function status(): string {
            if (root.assistants.length === 0) return root.notice.title;
            return root.assistants.map(assistant => assistant.name + ": " + (assistant.limits.length > 0
                ? assistant.limits.map(limit => root.limitName(limit) + " " + Math.round(limit.used) + "%").join(", ")
                : (root.paid(assistant) ? plugin.t("spent", "Spent in 7 days") + " " + root.money(assistant.spent) : root.problemText(assistant)))).join("\n");
        }
    }
}
