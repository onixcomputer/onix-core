# Bar settings for Noctalia v5: named bars under `bar.<name>` list widget
# names per section; `widget.<name>` gives a name its type and settings
# (a name without an entry is used as the widget type with defaults).
config:
let
  oskEnabled = config.onix.osk.enable;
in
{
  bar = {
    order = [ "main" ];

    main = {
      inherit (config.bar) position;
      thickness = config.bar.height + 4;
      background_opacity = config.opacity.bars;
      auto_hide = config.bar.displayMode == "auto_hide";
      margin_edge = if config.bar.floating then 4 else 0;
      margin_ends = 0;
      radius = 12;
      capsule = config.bar.showCapsule;
      start = [
        "launcher"
        "workspaces"
        "active_window"
      ];
      center = [
        "clock"
        "media"
      ];
      end = [
        "cpu"
        "ram"
        "disk"
        "tray"
        "network"
        "privacy"
        "fleet-cockpit"
        "rex-fleet"
        "bluetooth"
        "battery"
        "volume"
        "brightness"
        "notifications"
      ]
      ++ (if oskEnabled then [ "osk" ] else [ ])
      ++ [ "control-center" ];
    };

    # The v4-shaped `bar.widgets.*` keys used to be read as a v5 bar named
    # "widgets", and Settings saved overrides for it to the state-dir
    # settings.toml. Keep that leftover bar off so it never doubles `main`.
    widgets.enabled = false;
  };

  widget = {
    workspaces = {
      label_source = "id";
      max_label_chars = 2;
      labels_only_when_occupied = true;
      hide_when_empty = true;
      focused_color = "primary";
      occupied_color = "secondary";
      empty_color = "secondary";
    };

    active_window.max_length = 145;

    clock = {
      format = "{:%a %b %d  %H:%M}";
      tooltip_format = "{:%A, %B %d, %Y}";
    };

    media = {
      max_length = 350;
      artist_first = true;
      title_scroll = "always";
    };

    cpu = {
      type = "sysmon";
      stat = "cpu_usage";
    };
    ram = {
      type = "sysmon";
      stat = "ram_pct";
    };
    disk = {
      type = "sysmon";
      stat = "disk_used_pct";
      path = "/";
    };

    # Quiet glyph until something needs attention; see plugins/fleet-cockpit.
    fleet-cockpit.type = "brittonr/fleet-cockpit:cockpit";
    rex-fleet.type = "brittonr/rex-fleet:fleet";

    battery = {
      display_mode = "graphic";
      device = "auto";
    };

    volume.actions.middle = "exec pwvucontrol || pavucontrol";
  }
  // (
    if oskEnabled then
      {
        osk = {
          type = "custom_button";
          glyph = "keyboard";
          tooltip = "On-screen keyboard";
          actions.left = "exec onix-osk toggle";
        };
      }
    else
      { }
  );
}
