# Scry icon

`icon.png` is the supplied Scry logo, also used by the web UI as
`priv/static/images/scry-logo.png`. Non-Windows trays use this PNG.

`icon.ico` contains square 16, 24, 32, 48, and 64 pixel variants, with
transparent padding to preserve the original aspect ratio. Windows trays,
the MSI shortcut, and the installed-app entry use this ICO. The favicon is
a copy at `priv/static/favicon.ico`.

After replacing the ICO, run `go run gen_icon.go` from `tray/` to regenerate
`rsrc_windows_amd64.syso`. Commit the resource with the icon: Go links it
into the Windows executable automatically, including in the release build.
The generator pins `github.com/akavel/rsrc` to v0.10.2.
