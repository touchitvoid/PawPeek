// Package bundle shares the desktop meter artwork and layout with the Windows host.
package bundle

import (
	_ "embed"
	"encoding/base64"
)

//go:embed InlineLayout.js
var layout string

//go:embed Sparkline.js
var sparkline string

//go:embed Pixel.js
var meter string

//go:embed Companions.webp
var companions []byte

//go:embed SPARKLE_PUBLIC_KEY
var UpdatePublicKey string

func Script() string {
	return "(() => {\n" + layout + "\n" + sparkline + "\n" + meter +
		"\nconst companionArt = 'data:image/webp;base64," + base64.StdEncoding.EncodeToString(companions) +
		"';\ninstallPulse(); return !!globalThis.pawPeek; })()"
}
