// Package bundle shares the desktop meter artwork and layout with the Windows host.
package bundle

import (
	_ "embed"
	"encoding/base64"
	"encoding/json"
)

//go:embed InlineLayout.js
var layout string

//go:embed Sparkline.js
var sparkline string

//go:embed Pixel.js
var meter string

//go:embed Companions.webp
var companions []byte

//go:embed CompanionsGlobal.webp
var global []byte

//go:embed CompanionsChina.webp
var china []byte

//go:embed CompanionsChinaSeed.webp
var chinaSeed []byte

//go:embed assets/DeepSeek.png
var DeepSeekIcon []byte

var CompanionArt = map[string][]byte{
	"classic": companions, "global": global, "china": china, "chinaSeed": chinaSeed,
}

//go:embed SPARKLE_PUBLIC_KEY
var UpdatePublicKey string

func Script() string {
	art := make(map[string]string, len(CompanionArt))
	for name, data := range CompanionArt {
		art[name] = "data:image/webp;base64," + base64.StdEncoding.EncodeToString(data)
	}
	images, _ := json.Marshal(art)
	return "(() => {\n" + layout + "\n" + sparkline + "\n" + meter +
		"\nconst companionArt = " + string(images) +
		";\ninstallPulse(); return !!globalThis.pawPeek; })()"
}
