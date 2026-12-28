// Package bundle shares the desktop meter artwork and layout with the Windows host.
package bundle

import (
	"embed"
	"encoding/base64"
	"encoding/json"
	"strings"
)

//go:embed Locales.json
var Locales string

//go:embed InlineLayout.js
var layout string

//go:embed DeepSeekHarness.js
var deepSeekHarness string

//go:embed Antigravity.js
var antigravity string

//go:embed Antigravity.sql
var AntigravityQuery string

// Check the Hub's page markers before sending any images or settings to a loopback target.
var HubCheck = "(() => {\n" + layout + "\n" + antigravity + "\nreturn antigravity().accepts(); })()"

//go:embed Sparkline.js
var sparkline string

//go:embed Live2D.js
var live2D string

//go:embed live/*.js
var rigs embed.FS

//go:embed Pixel.js
var meter string

//go:embed GptDragon.webp
var GPTDragon []byte

//go:embed Companions.webp
var companions []byte

//go:embed CompanionsGlobal.webp
var global []byte

//go:embed CompanionsChina.webp
var china []byte

//go:embed CompanionsChinaSeed.webp
var chinaSeed []byte

//go:embed CompanionsDrool.webp
var classicDrool []byte

//go:embed CompanionsGlobalDrool.webp
var globalDrool []byte

//go:embed CompanionsChinaDrool.webp
var chinaDrool []byte

//go:embed CompanionsChinaSeedDrool.webp
var chinaSeedDrool []byte

//go:embed assets/DeepSeek.png
var DeepSeekIcon []byte

var CompanionArt = map[string][]byte{
	"classic": companions, "global": global, "china": china, "chinaSeed": chinaSeed,
}

var DroolArt = map[string][]byte{
	"classic": classicDrool, "global": globalDrool, "china": chinaDrool, "chinaSeed": chinaSeedDrool,
}

var DroolCuts = map[string][]int{
	"classic":   {0, 270, 466, 637, 827, 1086},
	"global":    {0, 255, 415, 597, 828},
	"china":     {0, 245, 400, 529, 669, 811, 960, 1164},
	"chinaSeed": {0, 245, 400, 529, 669, 811, 960, 1164},
}

//go:embed SPARKLE_PUBLIC_KEY
var UpdatePublicKey string

func Script() string {
	files, err := rigs.ReadDir("live")
	if err != nil {
		panic(err)
	}
	var characters strings.Builder
	for _, file := range files {
		code, err := rigs.ReadFile("live/" + file.Name())
		if err != nil {
			panic(err)
		}
		characters.Write(code)
		characters.WriteByte('\n')
	}
	art := make(map[string]string, len(CompanionArt)+len(DroolArt)+1)
	art["dragon"] = "data:image/webp;base64," + base64.StdEncoding.EncodeToString(GPTDragon)
	for name, data := range CompanionArt {
		art[name] = "data:image/webp;base64," + base64.StdEncoding.EncodeToString(data)
		art[name+"Drool"] = "data:image/webp;base64," + base64.StdEncoding.EncodeToString(DroolArt[name])
	}
	images, _ := json.Marshal(art)
	return "((kind) => {\n" + layout + "\n" + deepSeekHarness + "\n" + antigravity + "\n" +
		sparkline + "\n" + live2D + "\n" + characters.String() + meter +
		"\nconst meterLocales = " + Locales + ";\nconst companionArt = " + string(images) +
		";\nreturn installPulse(kind); })"
}
