using System.Globalization;
using System.Windows.Controls.Primitives;

namespace UVSM;

internal sealed partial class Dashboard
{
    Action SaveEdits = () => { };
    Action RefreshSettings = () => { };
    void Edited()
    {
        if (building || page != 2) return;
        dirty = true;
        RefreshSettings();
    }
    TextBox Edit(string initial, double width = 216)
    {
        var box = Field(initial, width);
        box.TextChanged += (_, _) => Edited();
        return box;
    }
    CheckBox Flag(string label, bool initial)
    {
        var check = Check(label, initial);
        check.Checked += (_, _) => Edited();
        check.Unchecked += (_, _) => Edited();
        return check;
    }
    ComboBox Select(string[] values, int selected)
    {
        var c = Choice(values, selected);
        c.SelectionChanged += (_, _) => Edited();
        return c;
    }
    UIElement Settings(int active)
    {
        building = true;
        var nameEdit = Edit(P.Name);
        var pass = new PasswordBox { Width = 216 };
        pass.PasswordChanged += (_, _) => Edited();
        var port = Edit(P.Port.ToString());
        var listed = Flag("List in community browser", P.Listed);
        var cross = Flag("Enable crossplay", P.Crossplay);
        var serverTab = Col(Card("Identity & access", Row("Server name", nameEdit), Row("Server join password", pass),
            Note("Leave blank to keep your password. Use at least five characters, separate from your server name and Steam password.")),
            Card("Network", Row("Game port", port), listed, cross,
            Note("Crossplay allows Steam, Xbox and App Store players. Share a join code instead of a LAN address.")),
            Card("Current world", Pair(Text(P.World), Btn("Manage world & backups", () => Go(1)))));

        var lockHint = Note("");
        var keys = Keys(out var readKeys, out var readPreset, out var keepModifiers);
        var keysTab = Col(lockHint, keys);
        var plan = P.Plan;
        var cpu = Flag("Reduce CPU use when the server is empty", plan.Limit);
        var restart = Select(["Off", "Daily", "Every 6 hours"], (int)plan.RestartMode);
        var restartAt = Edit(plan.RestartAt.ToString("HH:mm", CultureInfo.InvariantCulture));
        var update = Select(["Manual only", "Daily", "Every 6 hours, if empty", "Every 6 hours, with countdown"], (int)plan.UpdateMode);
        var updateAt = Edit(plan.UpdateAt.ToString("HH:mm", CultureInfo.InvariantCulture));
        var interval = Edit(plan.Interval.ToString());
        var keep = Edit(plan.Keep.ToString());
        var saveSeconds = Edit(P.AutoSave.ToString());
        var rolling = Edit(P.Rolling.ToString());
        var memoryLimit = Edit(plan.MemoryMB.ToString());
        var quiet = Flag("Skip maintenance warnings when nobody is online", plan.Quiet);
        string updateRisks = "SteamCMD can replace files throughout " + Path.GetDirectoryName(P.Server) +
            ". Back up that installation separately. The server stops first, then UVSM snapshots the selected world if present. Failure leaves it stopped.";
        var now = Btn("Update server now…", async () =>
        {
            if (dirty) { server.Say("Save or discard your edits before updating."); return; }
            if (P.Steam.Length == 0) { server.Say("Select SteamCMD in Settings → App and save first."); return; }
            if (Ask("Disconnect players and update this installation?\n\n" + updateRisks)) await server.Maintenance(true);
        });
        var automate = Col(Card("Idle CPU use", cpu, Note("After 15 seconds empty, target 5% of one core. Startup, saves and detected connection attempts release the limit. RAM stays allocated. The first join may time out. Disable if joining is unreliable. Save to apply immediately.")),
            Card("Scheduled restarts", Row("Restart", restart), Row("Local time (HH:mm)", restartAt), Note("Restarts disconnect players. Windows tray warnings appear before maintenance.")),
            Card("Server updates", Row("Update schedule", update), Row("Local time (HH:mm)", updateAt),
                Wrap(now), Note("A schedule authorizes repeated SteamCMD changes while running. " + updateRisks)),
            Card("Backup snapshots", Row("Back up every (hours)", interval), Row("Active snapshots per world", keep),
                Note("Older automatic copies move to backups\\Retired. Tagged copies stay active. Both use disk space.")),
            Card("World autosaves", Row("Save every (seconds)", saveSeconds), Row("Keep rolling copies", rolling),
                Note("Valheim applies its own autosave settings on the next start.")));

        var steamPath = P.Steam;
        var tool = Note(steamPath.Length == 0 ? "No SteamCMD selected" : steamPath);
        var steam = Btn("Choose SteamCMD for updates…", () =>
        {
            var f = PickExe(Window, "steamcmd.exe"); if (f == null) return;
            tool.Text = steamPath = f; Edited();
        });
        var sound = Check("Play a sound when a character joins", P.JoinSound);
        sound.Click += (_, _) =>
        {
            try { server.Save(P with { JoinSound = sound.IsChecked == true }); }
            catch (Exception e) { sound.IsChecked = P.JoinSound; ShowError(Window, e); }
        };
        var app = Col(Card("About UVSM", Text(Title, 17, "Text", true), Note("Windows QA 3 · Independent community software. Developed by Unofficial Valheim Server Manager contributors with assistance from AI coding tools."),
            Wrap(Btn("License, use terms and privacy", () => Terms(LocalData.Documents(), false, Window)), Btn("Help", () => Help(Window)))),
            Card("Server installation", Note(P.Server), tool, Wrap(steam),
                Note("Stop before changing installation paths. Use World & Backups to select another installation.")),
            Card("Background operation", Note("Close this window to keep running in the Windows tray. Reopen from the tray or launch UVSM again. Stop before quitting, signing out or updating. UVSM does not register a service or start at login."),
                Wrap(Btn("Open local data", () => Open(server.Root)), Btn("Quit Command Center", Quit))),
            Card("Memory", Row("Warning threshold (MB)", memoryLimit), Note("Combined server and manager use. This is a warning only.")),
            Card("Windows notifications", sound, Note("Plays the Windows system sound. This preference applies immediately."), quiet,
                Note("These warnings appear on this PC. They do not appear in game chat.")));
        var views = new UIElement[] { serverTab, keysTab, automate, app };
        var tabs = new UniformGrid { Rows = 1 };
        var editor = Scroll(views[active]);
        var desc = Note("");
        var error = Text("", 13, "Warn", true);
        var action = Btn("Save settings", () => SaveEdits(), true);
        var saveState = Text("", 14, "Text", true);
        void ShowTab(int i)
        {
            active = i;
            for (int j = 0; j < 4; j++) ((Button)tabs.Children[j]).Background = i == j ? Ink("Selected") : Ink("Card");
            desc.Text = new[]{"Name, password and how players find your server.","Tune portals, building, combat and survival.",
                "Restarts, updates and world protection. Times are local to this PC.","Background operation, memory, notifications and legal documents."}[i];
            editor.Content = views[i];
            editor.ScrollToTop();
        }
        foreach (var title in new[] { "Server", "World Keys", "Automation", "App" })
        {
            var i = tabs.Children.Count;
            tabs.Children.Add(Btn(title, () => ShowTab(i)));
        }
        ShowTab(active);
        bool? lastDirty = null;
        RefreshSettings = () =>
        {
            keys.IsEnabled = server.Stopped;
            keys.Opacity = server.Stopped ? 1 : 0.52;
            lockHint.Text = server.Stopped ? "Save your changes, then start the server to apply them." : "World keys locked. Stop the server and wait until the status reads Stopped.";
            lockHint.Foreground = Ink(server.Stopped ? "Sub" : "Warn");
            action.IsEnabled = dirty && !server.Busy;
            now.IsEnabled = !server.Busy;
            sound.IsEnabled = !server.Busy;
            steam.IsEnabled = server.Stopped;
            updateAt.IsEnabled = update.SelectedIndex == 1;
            restartAt.IsEnabled = restart.SelectedIndex == 1;
            if (dirty != lastDirty)
            {
                links[2].Content = IconLabel(navIcons[2], dirty ? "Settings   •" : "Settings");
                saveState.Text = dirty ? "Unsaved changes" : "All changes saved";
            }
            lastDirty = dirty;
        };
        SaveEdits = () =>
        {
            if (server.Busy || !dirty || page != 2) return;
            try
            {
                TimeOnly Time(TextBox box) => TimeOnly.TryParseExact(box.Text, "HH:mm", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var time) ? time : throw new UserError("Use local time in 24-hour HH:mm format.");
                var updated = P with
                {
                    Name = nameEdit.Text.Trim(),
                    ProtectedJoin = pass.Password.Length == 0 ? P.ProtectedJoin : LocalData.Protect(pass.Password),
                    Port = Number(port, "port"),
                    Listed = listed.IsChecked == true,
                    Crossplay = cross.IsChecked == true,
                    Keys = readKeys(),
                    Preset = readPreset(),
                    Modifiers = keepModifiers() ? P.Modifiers : [],
                    AutoSave = Number(saveSeconds, "autosaves"),
                    Rolling = Number(rolling, "rolling copies"),
                    Steam = steamPath,
                    Plan = new Schedule
                    {
                        Interval = Number(interval, "backup interval"),
                        Keep = Number(keep, "backup retention"),
                        RestartMode = (Restart)restart.SelectedIndex,
                        RestartAt = restartAt.IsEnabled ? Time(restartAt) : P.Plan.RestartAt,
                        UpdateMode = (Update)update.SelectedIndex,
                        UpdateAt = updateAt.IsEnabled ? Time(updateAt) : P.Plan.UpdateAt,
                        Limit = cpu.IsChecked == true,
                        MemoryMB = Number(memoryLimit, "memory threshold"),
                        Quiet = quiet.IsChecked == true
                    }
                };
                updated.Validate(LocalData.Unlock(updated));
                if (updated.Plan.UpdateMode != Update.Manual && (updated.Plan.UpdateMode != P.Plan.UpdateMode ||
                    updated.Plan.UpdateAt != P.Plan.UpdateAt || updated.Steam != P.Steam) &&
                    !Ask("Authorize repeated scheduled updates while running?\n\n" + updateRisks)) return;
                server.Save(updated);
                dirty = false;
                server.Say("Settings saved. Server and world changes apply on next start.");
                Go(2, active);
            }
            catch (Exception e) { error.Text = Server.Explain(e); }
        };
        building = false;
        return Frame(Pad(Col(tabs, desc), 24, 11), Pad(editor, 24, 0),
            Pad(Col(error, Pair(Col(saveState, Note("Server and world changes apply on next start. Automation applies when saved.")),
                Wrap(Btn("Discard", () => Go(2, active)), action))), 20, 10, "Card"));
    }

    StackPanel Keys(out Func<Dictionary<string, string>> read, out Func<string> preset, out Func<bool> modifiers)
    {
        var panel = Col();
        var find = Field("", 270);
        AutomationProperties.SetName(find, "Find a world key");
        panel.Children.Add(Row("Find a world key", Stack(true, find, Btn("Clear", () => { find.Clear(); find.Focus(); })), "Search by name or effect."));
        var searchables = new List<(string Terms, FrameworkElement Row)>();
        var inputs = new List<Func<(string Key, string? Value)>>();
        var groups = new List<(FrameworkElement Box, List<FrameworkElement> Rows)>();
        var initial = new Dictionary<string, string>(P.Keys, StringComparer.OrdinalIgnoreCase);
        string[] order = ["Portals & exploration", "Building & resources", "Stamina & survival",
            "Death & progression", "Combat & raids", "Advanced: world level"];
        foreach (var group in KeySpec.All.GroupBy(x => x.Group).OrderBy(g => Array.IndexOf(order, g.Key)))
        {
            var rows = new List<FrameworkElement>();
            foreach (var k in group)
            {
                if (k.Name == "allheavysnow") continue;
                FrameworkElement row;
                var enabled = initial.TryGetValue(k.Name, out var value);
                if (k.Name == "noheavysnow")
                {
                    var snow = Select(["Normal", "Disabled", "All building pieces"], enabled ? 1 : initial.ContainsKey("allheavysnow") ? 2 : 0);
                    row = Row("Heavy-snow damage", snow, "Wear protection overrides snow damage.");
                    inputs.Add(() => snow.SelectedIndex switch { 1 => ("noheavysnow", ""), 2 => ("allheavysnow", ""), _ => ("", null) });
                }
                else if (k.Kind == "toggle")
                {
                    var flag = Flag(k.Title, enabled);
                    row = Col(flag, Note(k.Summary));
                    inputs.Add(() => (k.Name, flag.IsChecked == true ? "" : null));
                }
                else
                {
                    var number = Edit(value ?? "", 82);
                    var hint = k.Kind == "integer" ? "Whole number 0–10. Default 0." : "100% is normal. No documented min/max.";
                    var reset = Btn("Reset", () => number.Clear());
                    AutomationProperties.SetName(number, k.Title);
                    row = Row(k.Title, Stack(true, number, Pad(Text(k.Kind == "percent" ? "%" : ""), 4, 0), reset), k.Summary + " " + hint);
                    inputs.Add(() => (k.Name, string.IsNullOrWhiteSpace(number.Text) ? null : number.Text.Trim()));
                }
                row.Margin = new Thickness(0, 4, 0, 8);
                rows.Add(row);
                searchables.Add((k.Name + " " + k.Title + " " + k.Summary + (k.Name == "noheavysnow" ? " allheavysnow" : ""), row));
            }
            var card = Card(group.Key, rows.Cast<UIElement>().ToArray());
            panel.Children.Add(card); groups.Add((card, rows));
        }
        var empty = Note("No built-in keys match your search."); empty.Visibility = Visibility.Collapsed;
        panel.Children.Add(empty);
        find.TextChanged += (_, _) =>
        {
            foreach (var (s, r) in searchables) r.Visibility = s.Contains(find.Text.Trim(), StringComparison.OrdinalIgnoreCase) ? Visibility.Visible : Visibility.Collapsed;
            foreach (var (b, rows) in groups) b.Visibility = rows.Any(r => r.Visibility == Visibility.Visible) ? Visibility.Visible : Visibility.Collapsed;
            empty.Visibility = groups.Any(g => g.Box.Visibility == Visibility.Visible) ? Visibility.Collapsed : Visibility.Visible;
        };
        var presets = Select(["No preset", .. Profile.Presets], Array.IndexOf(Profile.Presets, P.Preset) + 1);
        preset = () => presets.SelectedIndex <= 0 ? "" : Profile.Presets[presets.SelectedIndex - 1];
        var keep = Flag("Keep imported modifiers", true);
        keep.Visibility = P.Modifiers.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        modifiers = () => keep.IsChecked == true;
        var customs = Col();
        var custom = new Dictionary<UIElement, (TextBox Key, TextBox Value)>();
        void Add(string key, string value)
        {
            var k = Edit(key, 180); var v = Edit(value, 145);
            AutomationProperties.SetName(k, "Custom key"); AutomationProperties.SetName(v, "Optional value");
            var line = Wrap(k, v);
            line.Children.Add(Btn("Remove", () => { customs.Children.Remove(line); custom.Remove(line); Edited(); }));
            customs.Children.Add(line); custom[line] = (k, v);
        }
        foreach (var (k, v) in initial) if (KeySpec.Find(k) == null) Add(k, v);
        panel.Children.Add(Card("Preset & custom keys", Row("Apply preset first", presets), keep,
            Note(string.Join(", ", P.Modifiers.Select(m => m.Key + " " + m.Value))),
            Note("Blank numeric fields use the preset or default. Leave a custom value blank for a toggle."),
            customs, Wrap(Btn("Add custom key", () => { Add("", ""); Edited(); }))));
        read = () =>
        {
            Dictionary<string, string> result = new(StringComparer.OrdinalIgnoreCase);
            foreach (var input in inputs)
            {
                var (k, v) = input(); if (v != null) result.Add(k, v);
            }
            foreach (var (k, v) in custom.Values)
            {
                string name = k.Text.Trim();
                if (KeySpec.Find(name) != null || !result.TryAdd(name, v.Text.Trim())) throw new UserError("Use the built-in editor or remove a duplicate custom key.");
            }
            return result;
        };
        return panel;
    }
}
