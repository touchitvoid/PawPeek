package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"unsafe"

	bundle "pawpeek"
)

type updateStatus struct {
	Current    string `json:"current"`
	Latest     string `json:"latest"`
	Busy       bool   `json:"busy"`
	Downloaded *int64 `json:"downloaded,omitempty"`
	Total      int64  `json:"total,omitempty"`
}

type downloadedUpdate struct {
	path  string
	asset *asset
}

func updateErrorText(err error) string {
	if code, ok := err.(githubStatus); ok {
		return fmt.Sprintf(tr("GitHub 返回 %d，请确认仓库已有公开正式版"), code)
	}
	return tr(err.Error())
}

func (t *installer) checkForUpdates(manual bool) (*downloadedUpdate, error) {
	if repository == "" {
		return nil, errors.New(tr("未配置更新仓库"))
	}
	arch := runtime.GOARCH
	if arch == "amd64" {
		arch = "x64"
	}
	name := appName + "-Windows-" + arch + ".exe"
	release, err := getLatest(repository)
	if err != nil {
		if errors.Is(err, invalidRelease) {
			t.updates.Store(nil)
		}
		return nil, err
	}
	next, err := release.update(version, name)
	if err != nil || next == nil {
		t.updates.Store(nil)
		return nil, err
	}
	baseURL := "https://github.com/" + repository + "/releases/download/" + release.Tag + "/"
	if err := next.verifyRelease(baseURL, bundle.UpdatePublicKey, release.Tag); err != nil {
		t.updates.Store(nil)
		return nil, err
	}
	t.updates.Store(&updateStatus{Current: version, Latest: release.Tag, Busy: true})
	if !manual {
		return nil, nil
	}
	title := wide(appName + " · " + tr("检查更新"))
	msg := wide(fmt.Sprintf(tr("从 GitHub 的 %s 下载 %s %s？\n校验通过后，可选择何时重启并更新。"), repository, appName, release.Tag))
	const confirm = 0x10124 // MB_SETFOREGROUND | MB_DEFBUTTON2 | MB_ICONQUESTION | MB_YESNO
	choice, _, _ := user.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), confirm)
	if choice != 6 {
		return nil, nil
	}
	report := func(received int64) {
		t.post(func() {
			t.updates.Store(&updateStatus{Current: version, Latest: release.Tag, Busy: true, Downloaded: &received, Total: next.Size})
			t.renderUpdate()
			if received == 0 {
				t.layoutUpdate(true)
				t.show()
			}
		})
	}
	report(0)
	body, err := fetchRelease(baseURL + name)
	if err != nil {
		return nil, err
	}
	defer body.Close()
	home, err := os.UserHomeDir()
	if err != nil {
		return nil, err
	}
	downloads := filepath.Join(home, "Downloads")
	if err = os.MkdirAll(downloads, 0700); err != nil {
		return nil, err
	}
	dir, err := os.MkdirTemp(downloads, appName+"-"+release.Tag+"-")
	if err != nil {
		return nil, err
	}
	path, err := next.save(&downloadReader{Reader: body, total: next.Size, report: report}, dir)
	if err != nil {
		os.Remove(dir)
		return nil, err
	}
	// Preserve Windows' normal protection for downloaded executables.
	if err = markDownload(path); err != nil {
		os.Remove(path)
		os.Remove(dir)
		return nil, errors.New(tr("无法保留 Windows 下载来源标记，请从 GitHub Releases 手动下载"))
	}
	return &downloadedUpdate{path, next}, nil
}

func markDownload(path string) error {
	return os.WriteFile(path+":Zone.Identifier", []byte("[ZoneTransfer]\r\nZoneId=3\r\n"), 0600)
}
