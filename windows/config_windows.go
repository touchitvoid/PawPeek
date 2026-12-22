package main

import (
	"encoding/json"
	"errors"
	"sync/atomic"

	bundle "pawpeek"
)

var (
	appName, version, repository string
	pulseScript                  = bundle.Script()
	translations                 map[string]map[string]string
	// The registry stores the index. Append new options without reordering existing ones.
	languageOptions = []struct{ code, name string }{
		{"system", ""}, {"zh-Hans", "简体中文"}, {"zh-Hant", "繁體中文"},
		{"en", "English"}, {"ja", "日本語"}, {"ko", "한국어"},
	}
	languageIndex  atomic.Uint32
	systemLanguage string
)

func init() {
	if err := json.Unmarshal([]byte(bundle.Locales), &translations); err != nil {
		panic(err)
	}
	id, _, _ := kernel.NewProc("GetUserDefaultUILanguage").Call()
	switch id & 0x3ff {
	case 4: // Chinese
		switch id {
		case 0x0404, 0x0c04, 0x1404, 0x7c04: // Taiwan, Hong Kong, Macao, Traditional
			systemLanguage = "zh-Hant"
		default:
			systemLanguage = "zh-Hans"
		}
	case 17:
		systemLanguage = "ja"
	case 18:
		systemLanguage = "ko"
	default:
		systemLanguage = "en"
	}
	if index := readSetting(settingsKey, "Language", 0); index < uint32(len(languageOptions)) {
		languageIndex.Store(index)
	}
}

func languagePreference() string {
	return languageOptions[languageIndex.Load()].code
}

func setLanguagePreference(code string) error {
	for i, option := range languageOptions {
		if option.code == code {
			languageIndex.Store(uint32(i))
			if !writeSetting("Language", uint32(i)) {
				return errors.New(tr("无法保存语言设置，仅本次生效。"))
			}
			break
		}
	}
	return nil
}

func currentLanguage() string {
	if code := languagePreference(); code != "system" {
		return code
	}
	return systemLanguage
}

func tr(key string) string {
	if text := translations[currentLanguage()][key]; text != "" {
		return text
	}
	return key
}
