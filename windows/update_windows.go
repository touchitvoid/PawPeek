package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"unsafe"
)

type updateStatus struct {
	Current string `json:"current"`
	Latest  string `json:"latest"`
	Busy    bool   `json:"busy"`
}

func (t *installer) checkForUpdates(manual bool) (string, error) {
	if repository == "" {
		return "", errors.New("未配置更新仓库")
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
		return "", err
	}
	next, err := release.update(version, name)
	if err != nil || next == nil {
		t.updates.Store(nil)
		if err != nil {
			return "", err
		}
		if manual {
			return "已是最新版本 " + version, nil
		}
		return "", nil
	}
	t.updates.Store(&updateStatus{Current: version, Latest: release.Tag, Busy: true})
	if !manual {
		return "", nil
	}
	title := wide(appName + " · 检查更新")
	msg := wide(fmt.Sprintf("从 GitHub 的 %s 下载 %s %s？\n下载后将校验文件，退出后可用新版替换旧文件。", repository, appName, release.Tag))
	const confirm = 0x10124 // MB_SETFOREGROUND | MB_DEFBUTTON2 | MB_ICONQUESTION | MB_YESNO
	choice, _, _ := user.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), confirm)
	if choice != 6 {
		return "", nil
	}
	t.post(func() { setText(t.update, "下载中…") })
	body, err := fetchRelease("https://github.com/" + repository + "/releases/download/" + release.Tag + "/" + name)
	if err != nil {
		return "", err
	}
	defer body.Close()
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	downloads := filepath.Join(home, "Downloads")
	if err = os.MkdirAll(downloads, 0700); err != nil {
		return "", err
	}
	dir, err := os.MkdirTemp(downloads, appName+"-"+release.Tag+"-")
	if err != nil {
		return "", err
	}
	path, err := next.save(body, dir)
	if err != nil {
		os.Remove(dir)
		return "", err
	}
	// Preserve Windows' normal protection for downloaded executables.
	if err = os.WriteFile(path+":Zone.Identifier", []byte("[ZoneTransfer]\r\nZoneId=3\r\n"), 0600); err != nil {
		os.Remove(path)
		os.Remove(dir)
		return "", errors.New("无法保留 Windows 下载来源标记，请从 GitHub Releases 手动下载")
	}
	explorer := filepath.Join(os.Getenv("SystemRoot"), "explorer.exe")
	if proc := exec.Command(explorer, dir); proc.Start() == nil {
		go proc.Wait()
	}
	return "校验通过。请在退出客户端和 " + appName + " 后，用下载的新版本替换旧文件。\n" + path, nil
}
