//go:build ignore

// Run from tray/: go run gen_icon.go
// Regenerate the Windows executable icon resource from assets/icon.ico.
package main

import (
	"log"
	"os"
	"os/exec"
)

func main() {
	cmd := exec.Command("go", "run", "github.com/akavel/rsrc@v0.10.2", "-ico", "assets/icon.ico", "-arch", "amd64", "-o", "rsrc_windows_amd64.syso")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		log.Fatal(err)
	}
}
