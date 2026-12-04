//go:build windows

package main

import _ "embed"

// Windows systray expects ICO data, not PNG.
//
//go:embed assets/icon.ico
var icon []byte
