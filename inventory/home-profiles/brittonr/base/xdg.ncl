# XDG directories and MIME type associations — source of truth.
#
# Centralizes user directories and all default application mappings
# that are otherwise scattered across media-viewers, thunar, firefox,
# and typst modules.
#
# Consumed by: xdg.nix (home-manager xdg options)
# Validated at `ncl export` time.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/home-profiles/brittonr/base/xdg.ncl
#   3. Commit .ncl
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let isMimeType = fun value =>
  std.is_string value
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]*/[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]*$" value
in

let MimeKeys =
  std.contract.from_validator (fun group =>
    std.record.fields group
    |> std.array.filter (fun key => !isMimeType key)
    |> match {
      [] => 'Ok,
      [key, ..] => 'Error { message = "invalid MIME type key: %{key}" },
    }
  )
in

let UniqueMimeKeys =
  std.contract.from_validator (fun groups =>
    let entries =
      std.record.to_array groups
      |> std.array.flat_map (fun { value, .. } => std.record.to_array value)
    in
    let state =
      std.array.fold_left
        (fun state { field, .. } =>
          if state.duplicate != null then
            state
          else if std.record.has_field field state.seen then
            { seen = state.seen, duplicate = field }
          else
            { seen = std.record.insert field true state.seen, duplicate = null }
        )
        { seen = {}, duplicate = null }
        entries
    in
    if state.duplicate == null then
      'Ok
    else
      'Error { message = "duplicate MIME type key across groups: %{state.duplicate}" }
  )
in

let DesktopEntry =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.is_match "\\.desktop$" value => 'Ok,
    _ => 'Error { message = "must end with .desktop" },
  }
  )
in
let MimeGroup = std.contract.all_of [{ _ : Array DesktopEntry }, MimeKeys] in
let GroupedMimeApps = std.contract.all_of [{ _ : MimeGroup }, UniqueMimeKeys] in

let flattenMimeApps = fun groups =>
  std.record.to_array groups
  |> std.array.flat_map (fun { value, .. } => std.record.to_array value)
  |> std.array.fold_left
    (fun flat { field, value } => std.record.insert field value flat)
    {}
in

{
  userDirs = {
    documents | NonEmpty = "$HOME/Documents",
    download | NonEmpty = "$HOME/Downloads",
    music | NonEmpty = "$HOME/Music",
    pictures | NonEmpty = "$HOME/Pictures",
    videos | NonEmpty = "$HOME/Videos",
    extra = {
      SCREENSHOTS | NonEmpty = "$HOME/Pictures/Screenshots",
      PROJECTS | NonEmpty = "$HOME/git",
    },
  },

  # All MIME type → desktop entry mappings in one place.
  # Grouped by category for readability; exported flat for Home Manager.
  mimeApps | not_exported | GroupedMimeApps = {
    directories = {
      "inode/directory" = ["thunar.desktop"],
    },

    images = {
      "image/png" = ["org.gnome.gThumb.desktop"],
      "image/jpeg" = ["org.gnome.gThumb.desktop"],
      "image/jpg" = ["org.gnome.gThumb.desktop"],
      "image/gif" = ["org.gnome.gThumb.desktop"],
      "image/webp" = ["org.gnome.gThumb.desktop"],
      "image/bmp" = ["org.gnome.gThumb.desktop"],
      "image/svg+xml" = ["org.gnome.gThumb.desktop"],
      "image/tiff" = ["org.gnome.gThumb.desktop"],
    },

    video = {
      "video/mp4" = ["mpv.desktop"],
      "video/x-matroska" = ["mpv.desktop"],
      "video/webm" = ["mpv.desktop"],
      "video/avi" = ["mpv.desktop"],
      "video/quicktime" = ["mpv.desktop"],
    },

    documents = {
      "application/pdf" = ["org.gnome.Evince.desktop"],
    },

    web = {
      "x-scheme-handler/http" = ["librewolf.desktop"],
      "x-scheme-handler/https" = ["librewolf.desktop"],
      "text/html" = ["librewolf.desktop"],
      "application/xhtml+xml" = ["librewolf.desktop"],
    },

    typesetting = {
      "text/x-typst" = ["typstwriter.desktop"],
    },
  },
  flatMimeApps = flattenMimeApps mimeApps,
}
