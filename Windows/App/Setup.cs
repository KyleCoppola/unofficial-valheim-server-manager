namespace UVSM;

internal sealed partial class Dashboard
{
    async void Setup(bool import = false)
    {
        if (!Leave()) return;
        if (Configured) { try { server.RequireStopped(); } catch (Exception e) { server.Say(Server.Explain(e)); return; } }
        page = -1;
        stoppedOnly.Clear();
        var p = server.Profile ?? new Profile();
        var serverPath = p.Server;
        var steamPath = p.Steam;
        var exeLabel = Note(serverPath.Length > 0 ? serverPath : "Choose valheim_server.exe from an installed Windows server.");
        var steamLabel = Note(steamPath.Length > 0 ? steamPath : "Choose the extracted steamcmd.exe from Valve.");
        var review = Check("I’ve reviewed the linked Steam and Valheim terms.");
        var nameField = Field(p.Name); var worldField = Field();
        var password = new PasswordBox { Width = 220 };
        var port = Field(p.Port.ToString());
        var instructions = Text("", 14, "Warn");
        var fields = Col();
        var progress = Note("");
        var install = Btn("Install server", async () =>
        {
            if (review.IsChecked != true) { instructions.Text = "Read the Steam and Valheim terms and confirm your review."; return; }
            if (steamPath.Length == 0) { instructions.Text = "Select SteamCMD first."; return; }
            server.RequireStopped();
            if (!Ask($"Use {steamPath} with anonymous access to install a fresh server under {server.Root}\\installations? Partial downloads are retained.")) return;
            server.RequireStopped();
            // Never silently fall back to a previously selected installation after a failed download.
            serverPath = "";
            exeLabel.Text = "Waiting for the new installation.";
            instructions.Text = "";
            fields.IsEnabled = false;
            progress.Text = "Installing on this PC… Keep the app open. Use Console for progress.";
            try
            {
                await server.Run("Installing", async () =>
                {
                    serverPath = await server.Install(steamPath);
                    exeLabel.Text = serverPath;
                    instructions.Text = "Installed. Choose a world below.";
                    server.Say("Dedicated server installation verified.");
                });
                if (serverPath.Length == 0)
                {
                    exeLabel.Text = "No new installation was verified. Retry or choose an existing server.";
                    instructions.Text = server.Notice;
                }
            }
            finally { fields.IsEnabled = true; progress.Text = ""; }
        }, true);
        var guided = Col(Note("Download and extract the official SteamCMD first. The installer uses anonymous access and creates a new folder for each attempt. Progress can arrive in batches."),
            Wrap(Btn("Get SteamCMD from Valve", () => Open("https://developer.valvesoftware.com/wiki/SteamCMD")),
                Btn("Choose steamcmd.exe…", () => { var path = PickExe(Window, "steamcmd.exe"); if (path != null) steamLabel.Text = steamPath = path; })),
            steamLabel, Wrap(Btn("Steam terms", () => Open("https://store.steampowered.com/subscriber_agreement/")),
                Btn("Valheim EULA", () => Open("https://www.valheimgame.com/eula/"))), review, Wrap(install));
        guided.Visibility = Visibility.Collapsed;
        guided.Children.Add(Wrap(Btn("Back", () => guided.Visibility = Visibility.Collapsed)));
        async Task Commit(bool fromCopy)
        {
            server.RequireStopped();
            Safety.Program(serverPath, "valheim_server.exe");
            var candidate = p with
            {
                Name = nameField.Text.Trim(),
                World = worldField.Text.Trim(),
                Server = serverPath,
                Steam = steamPath,
                Plan = Profile.PlanForInstallation(p, serverPath, steamPath),
                Port = Number(port, "game port"),
                Keys = [],
                Modifiers = [],
                Preset = "",
                ProtectedJoin = Configured && password.Password.Length == 0 ? p.ProtectedJoin : LocalData.Protect(password.Password)
            };
            string? selected = null;
            if (fromCopy)
            {
                selected = PickWorld(Window);
                if (selected == null) return;
                if (!Ask($"Import a copy from {selected} into {server.Store.Live}? Only world data and tuning are selected. Review keys before Start.")) return;
            }
            else
            {
                candidate.Validate(LocalData.Unlock(candidate));
                if (World.Exists(server.Store.Live, candidate.World))
                {
                    if (!Ask($"Switch to the existing local world {candidate.World}? No world files will be replaced. Review its world keys before starting.")) return;
                    var src = World.Inspect(server.Store.Live, candidate.World);
                    if (src.Name == p.World) candidate = candidate with { Keys = p.Keys, Preset = p.Preset, Modifiers = p.Modifiers };
                    else candidate = candidate with { Keys = WorldImport.Metadata(src) };
                }
            }
            server.RequireStopped();
            fields.IsEnabled = false;
            var ok = false;
            try
            {
                await server.Run(fromCopy ? "Importing" : "Saving", async () =>
                {
                    if (selected != null)
                    {
                        var clear = LocalData.Unlock(candidate);
                        candidate = await Task.Run(() => server.Store.Import(selected, candidate, clear));
                    }
                    server.Save(candidate);
                    password.Clear();
                    ok = true;
                    server.Say("Ready. Review World Keys and Automation. Changing installations resets updates to manual.");
                });
            }
            finally { fields.IsEnabled = true; }
            if (ok) Go(0);
        }
        async void Finish(bool copy)
        {
            try { await Commit(copy); }
            catch (Exception e) { instructions.Text = Server.Explain(e); }
        }
        fields.Children.Add(Pair(Heading(Configured ? "World and installation" : "Set up your server"), Btn("Setup help", () => Help(Window))));
        fields.Children.Add(Note("Choose trusted tools on this PC. Keep an independent backup. Start with a disposable world."));
        fields.Children.Add(Card("1   Dedicated server", exeLabel, Wrap(
            Btn("Use an existing server…", () => { var path = PickExe(Window, "valheim_server.exe"); if (path != null) exeLabel.Text = serverPath = path; }),
            Btn("Help me set up a new server", () => guided.Visibility = Visibility.Visible)), guided));
        fields.Children.Add(Card("2   Server details", Row("Server name", nameField), Row("Server join password", password),
            Row("Game port", port), Note("Use at least five characters. Never enter your Steam password." + (Configured ? " Leave blank to keep the current password." : ""))));
        fields.Children.Add(Card("3   World", Row("World name", worldField),
            Note("Imports keep your destination server details and use the selected world’s name. New worlds are generated on first start."),
            Wrap(Btn("Import a world copy…", () => Finish(true)), Btn("Create or switch world", () => Finish(false), true))));
        if (Configured) fields.Children.Add(Wrap(Btn("Cancel", () => Go(0))));
        pane.Content = Frame(null, Scroll(Pad(fields, 26, 22)), Pad(Col(progress, instructions), 20, 5));
        Refresh();
        if (import) { await Dispatcher.Yield(DispatcherPriority.Background); Finish(true); }
    }
}
