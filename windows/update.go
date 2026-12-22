package main

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

var stableVersion = regexp.MustCompile(`^(0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){2}$`)
var releaseDigest = regexp.MustCompile(`^sha256:[a-f0-9]{64}$`)
var invalidRelease = errors.New("发布版本、安装包或校验信息不完整")

type githubStatus int

func (code githubStatus) Error() string {
	return fmt.Sprintf("GitHub HTTP %d", code)
}

type asset struct {
	Name, State, Digest string
	Size                int64
}
type release struct {
	Tag               string `json:"tag_name"`
	Draft, Prerelease bool
	Assets            []asset
}

func (r release) update(current, filename string) (*asset, error) {
	next, ok := strings.CutPrefix(r.Tag, "v")
	if !ok || r.Draft || r.Prerelease || !stableVersion.MatchString(next) || !stableVersion.MatchString(current) {
		return nil, invalidRelease
	}
	var a, b [3]int
	fmt.Sscanf(next, "%d.%d.%d", &a[0], &a[1], &a[2])
	fmt.Sscanf(current, "%d.%d.%d", &b[0], &b[1], &b[2])
	for i := range a {
		if a[i] < b[i] {
			return nil, nil
		}
		if a[i] > b[i] {
			break
		}
		if i == 2 {
			return nil, nil
		}
	}
	for _, f := range r.Assets {
		if f.Name == filename && f.State == "uploaded" && f.Size > 0 && f.Size <= 64<<20 && releaseDigest.MatchString(f.Digest) {
			return &f, nil
		}
	}
	return nil, invalidRelease
}

var updatesHTTP = &http.Client{
	Timeout: 90 * time.Second,
	CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) < 4 && via[0].URL.Host == "github.com" && req.URL.Scheme == "https" {
			switch req.URL.Host {
			case "github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com":
				return nil
			}
		}
		return invalidRelease
	},
}

func fetchRelease(url string) (io.ReadCloser, error) {
	resp, err := updatesHTTP.Get(url)
	if err != nil {
		return nil, errors.New("连接 GitHub 失败，请检查网络")
	}
	if resp.StatusCode != http.StatusOK {
		resp.Body.Close()
		return nil, githubStatus(resp.StatusCode)
	}
	return resp.Body, nil
}

func fetchMetadata(url string, limit int64) ([]byte, error) {
	body, err := fetchRelease(url)
	if err != nil {
		return nil, err
	}
	defer body.Close()
	data, err := io.ReadAll(io.LimitReader(body, limit+1))
	if err != nil || len(data) == 0 || int64(len(data)) > limit {
		return nil, invalidRelease
	}
	return data, nil
}

func (f *asset) verifyRelease(baseURL, publicKey, tag string) error {
	manifest, err := fetchMetadata(baseURL+"SHA256SUMS", 16<<10)
	if err != nil {
		return err
	}
	// Base64 signature with an optional CRLF.
	signature, err := fetchMetadata(baseURL+"SHA256SUMS.sig", int64(base64.StdEncoding.EncodedLen(ed25519.SignatureSize)+2))
	if err != nil {
		return err
	}
	return verifyManifest(publicKey, tag, f, manifest, signature)
}

func verifyManifest(publicKey, tag string, target *asset, manifest, signature []byte) error {
	key, err := base64.StdEncoding.Strict().DecodeString(strings.TrimSpace(publicKey))
	if err != nil || len(key) != ed25519.PublicKeySize {
		return invalidRelease
	}
	encoded := strings.TrimSuffix(strings.TrimSuffix(string(signature), "\n"), "\r")
	sig, err := base64.StdEncoding.Strict().DecodeString(encoded)
	if err != nil || len(encoded) != base64.StdEncoding.EncodedLen(ed25519.SignatureSize) || !ed25519.Verify(key, manifest, sig) {
		return invalidRelease
	}

	lines := strings.Split(string(manifest), "\n")
	if lines[0] != "# PawPeek "+tag || lines[len(lines)-1] != "" {
		return invalidRelease
	}
	digests := make(map[string]string)
	for _, line := range lines[1 : len(lines)-1] {
		hash, name, ok := strings.Cut(line, "  ")
		if !ok || name == "" || strings.ContainsAny(name, " \t\r") || digests[name] != "" || !releaseDigest.MatchString("sha256:"+hash) {
			return invalidRelease
		}
		digests[name] = "sha256:" + hash
	}
	if target == nil || target.Digest == "" || digests[target.Name] != target.Digest {
		return invalidRelease
	}
	return nil
}

// Only downloads report progress. Rechecking the staged file also uses save.
type downloadReader struct {
	io.Reader
	received, total int64
	lastReport      time.Time
	report          func(int64)
}

func (r *downloadReader) Read(p []byte) (int, error) {
	n, err := r.Reader.Read(p)
	r.received += int64(n)
	if n > 0 && r.received <= r.total && (r.received == r.total || time.Since(r.lastReport) >= 100*time.Millisecond) {
		r.lastReport = time.Now()
		r.report(r.received)
	}
	return n, err
}

func (f *asset) save(body io.Reader, dir string) (string, error) {
	path := filepath.Join(dir, f.Name)
	out, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return "", err
	}
	digest := sha256.New()
	n, copyErr := io.Copy(io.MultiWriter(out, digest), io.LimitReader(body, f.Size+1))
	closeErr := out.Close()
	if copyErr != nil || closeErr != nil || n != f.Size || "sha256:"+hex.EncodeToString(digest.Sum(nil)) != f.Digest {
		os.Remove(path)
		return "", errors.New("安装包校验失败，下载已丢弃")
	}
	return path, nil
}

func getLatest(repo string) (release, error) {
	var r release
	data, err := fetchMetadata("https://api.github.com/repos/"+repo+"/releases/latest", 2<<20)
	if err != nil {
		return r, err
	}
	if json.Unmarshal(data, &r) != nil {
		return r, invalidRelease
	}
	return r, nil
}
