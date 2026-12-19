package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"unicode"
)

func nativeDownloadTitle(title string) string {
	title = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || strings.ContainsRune(`<>:"/\|?*`, r) {
			return '_'
		}
		return r
	}, title)
	title = strings.Trim(title, " .")
	runes := []rune(title)
	if len(runes) > 80 {
		title = string(runes[:80])
	}
	for len(title) > 180 {
		runes = []rune(title)
		title = string(runes[:len(runes)-1])
	}
	title = strings.TrimRight(title, " .")
	if title == "" {
		title = "未命名劇集"
	}
	base := strings.ToUpper(strings.SplitN(title, ".", 2)[0])
	if base == "CON" || base == "PRN" || base == "AUX" || base == "NUL" || len(base) == 4 && (strings.HasPrefix(base, "COM") || strings.HasPrefix(base, "LPT")) && base[3] >= '0' && base[3] <= '9' {
		title = "_" + title
	}
	return title
}

func nativeDownloadNamedFolder(job nativeDownloadJob) bool {
	parts := strings.Split(job.Folder, "/")
	if job.Layout != 1 || (len(parts) != 3 && len(parts) != 4) || parts[len(parts)-2] != ".episodes" {
		return false
	}
	if len(parts) == 4 && parts[0] != job.Drama.Source {
		return false
	}
	title := parts[len(parts)-3]
	if title == "" || title == "." || title == ".." || strings.ContainsAny(title, `<>:"/\|?*`) || strings.Trim(title, " .") != title || len([]rune(title)) > 100 {
		return false
	}
	for _, r := range title {
		if unicode.IsControl(r) {
			return false
		}
	}
	episode := parts[len(parts)-1]
	prefix := strconv.Itoa(job.Index)
	if episode == prefix {
		return true
	}
	if !strings.HasPrefix(episode, prefix+"-") {
		return false
	}
	count, err := strconv.Atoi(strings.TrimPrefix(episode, prefix+"-"))
	return err == nil && count >= 2 && episode == fmt.Sprintf("%s-%d", prefix, count)
}

func (manager *nativeDownloads) safeDownloadDirectory(directory string) error {
	relative, err := filepath.Rel(manager.root, directory)
	if err != nil || filepath.IsAbs(relative) || relative == ".." || strings.HasPrefix(relative, ".."+string(filepath.Separator)) {
		return errors.New("下載目錄超出保存位置")
	}
	current := manager.root
	for _, part := range strings.Split(relative, string(filepath.Separator)) {
		current = filepath.Join(current, part)
		info, err := os.Lstat(current)
		if os.IsNotExist(err) {
			return nil
		}
		if err != nil {
			return err
		}
		if !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
			return errors.New("下載目錄包含非目錄或符號連結，已保留原檔")
		}
	}
	return nil
}

func (manager *nativeDownloads) namedDirectory(job nativeDownloadJob) string {
	directory := manager.jobDirectory(job)
	if job.Layout == 1 {
		return filepath.Dir(filepath.Dir(directory))
	}
	return directory
}

func nativeDownloadEntry(job nativeDownloadJob, entry string) string {
	if job.Layout == 1 {
		return filepath.Base(filepath.FromSlash(job.Folder)) + filepath.Ext(entry)
	}
	return entry
}

func (manager *nativeDownloads) assignNamedFolder(job *nativeDownloadJob) error {
	title := ""
	for _, existing := range manager.jobs {
		if existing.ID != job.ID && existing.Drama.ID == job.Drama.ID && existing.Layout == 1 {
			title = filepath.ToSlash(filepath.Dir(filepath.Dir(filepath.FromSlash(existing.Folder))))
			break
		}
	}
	if title == "" {
		base := nativeDownloadTitle(job.Drama.Title)
		if manager.bySource {
			base = job.Drama.Source + "/" + base
		}
		for ordinal := 1; ordinal <= 10000; ordinal++ {
			candidate := base
			if ordinal > 1 {
				candidate = fmt.Sprintf("%s (%d)", base, ordinal)
			}
			used := false
			for _, existing := range manager.jobs {
				if existing.Layout == 1 && strings.EqualFold(filepath.ToSlash(filepath.Dir(filepath.Dir(filepath.FromSlash(existing.Folder)))), candidate) {
					used = true
					break
				}
			}
			if _, err := os.Lstat(filepath.Join(manager.root, filepath.FromSlash(candidate))); err == nil {
				used = true
			} else if !os.IsNotExist(err) {
				return err
			}
			if !used {
				title = candidate
				break
			}
		}
	}
	if title == "" {
		return errors.New("無法分配不重複的劇名目錄")
	}
	for ordinal := 1; ordinal <= 10000; ordinal++ {
		episode := strconv.Itoa(job.Index)
		if ordinal > 1 {
			episode = fmt.Sprintf("%s-%d", episode, ordinal)
		}
		folder := title + "/.episodes/" + episode
		used := false
		for _, existing := range manager.jobs {
			if existing.ID != job.ID && existing.Layout == 1 && strings.EqualFold(existing.Folder, folder) {
				used = true
				break
			}
		}
		for _, relative := range []string{folder, title + "/" + episode + ".mp4", title + "/" + episode + ".m3u8"} {
			if _, err := os.Lstat(filepath.Join(manager.root, filepath.FromSlash(relative))); err == nil {
				used = true
			} else if !os.IsNotExist(err) {
				return err
			}
		}
		if !used {
			job.Layout, job.Folder = 1, folder
			return nil
		}
	}
	return errors.New("無法分配不重複的集數檔名")
}

func (manager *nativeDownloads) publishDownload(job nativeDownloadJob, entry string) (string, error) {
	if job.Layout != 1 {
		return entry, nil
	}
	if err := manager.safeDownloadDirectory(manager.jobDirectory(job)); err != nil {
		return "", err
	}
	source := filepath.Join(manager.jobDirectory(job), entry)
	name := nativeDownloadEntry(job, entry)
	target := filepath.Join(manager.namedDirectory(job), name)
	if _, err := os.Stat(source); os.IsNotExist(err) {
		if info, targetErr := os.Stat(target); targetErr == nil && info.Mode().IsRegular() && info.Size() > 0 {
			return name, nil
		}
		return "", err
	} else if err != nil {
		return "", err
	}
	if strings.HasSuffix(entry, ".m3u8") {
		data, err := os.ReadFile(source)
		if err != nil {
			return "", err
		}
		prefix := ".episodes/" + filepath.Base(manager.jobDirectory(job)) + "/"
		lines := strings.Split(string(data), "\n")
		for i, line := range lines {
			text := strings.TrimSpace(line)
			if text != "" && !strings.HasPrefix(text, "#") {
				lines[i] = prefix + text
				continue
			}
			lines[i] = nativePlaylistURI.ReplaceAllStringFunc(line, func(value string) string {
				match := nativePlaylistURI.FindStringSubmatch(value)
				return `URI="` + prefix + match[1] + `"`
			})
		}
		if err := nativeDownloadWrite(target, []byte(strings.Join(lines, "\n"))); err != nil {
			return "", err
		}
	} else if err := os.Rename(source, target); err != nil {
		return "", err
	}
	return name, nil
}

func (manager *nativeDownloads) removeJobFiles(job nativeDownloadJob) error {
	if err := manager.safeDownloadDirectory(manager.jobDirectory(job)); err != nil {
		return err
	}
	if job.Layout == 1 {
		for _, extension := range []string{".mp4", ".m3u8"} {
			err := os.Remove(filepath.Join(manager.namedDirectory(job), nativeDownloadEntry(job, "media"+extension)))
			if err != nil && !os.IsNotExist(err) {
				return err
			}
		}
	}
	if err := os.RemoveAll(manager.jobDirectory(job)); err != nil {
		return err
	}
	if job.Layout == 1 {
		_ = os.Remove(filepath.Dir(manager.jobDirectory(job)))
		_ = os.Remove(manager.namedDirectory(job))
	}
	return nil
}

type nativeDownloadNamingMove struct {
	ID      string `json:"id"`
	From    string `json:"from"`
	Folder  string `json:"folder"`
	Entry   string `json:"entry"`
	Publish bool   `json:"publish"`
}

func (manager *nativeDownloads) migrateDownloadNames() error {
	journal := filepath.Join(manager.root, ".download-naming.json")
	var moves []nativeDownloadNamingMove
	data, err := os.ReadFile(journal)
	if err == nil {
		if len(data) > 32<<20 || json.Unmarshal(data, &moves) != nil {
			return errors.New("下載目錄遷移記錄無效，已保留原檔")
		}
	} else if !os.IsNotExist(err) {
		return err
	} else {
		ids := make([]string, 0, len(manager.jobs))
		for id := range manager.jobs {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		for _, id := range ids {
			record := manager.jobs[id]
			if record.Layout == 1 {
				continue
			}
			move := nativeDownloadNamingMove{ID: id, From: record.Folder, Entry: record.File, Publish: record.State == "completed"}
			if err := manager.assignNamedFolder(&record.nativeDownloadJob); err != nil {
				return err
			}
			move.Folder = record.Folder
			moves = append(moves, move)
		}
		if len(moves) == 0 {
			return nil
		}
		data, err = json.Marshal(moves)
		if err != nil {
			return err
		}
		if err = nativeDownloadWrite(journal, data); err != nil {
			return err
		}
	}
	seen := map[string]bool{}
	targets := map[string]bool{}
	for _, move := range moves {
		record := manager.jobs[move.ID]
		if record == nil || seen[move.ID] || (move.From != "" && move.From != record.Drama.Source+"/"+record.ID) ||
			(move.Entry != "" && move.Entry != "media.mp4" && move.Entry != "index.m3u8") {
			return errors.New("下載目錄遷移資料不一致，已保留原檔")
		}
		seen[move.ID] = true
		planned := record.nativeDownloadJob
		planned.Layout, planned.Folder = 1, move.Folder
		key := strings.ToLower(move.Folder)
		if targets[key] {
			return errors.New("下載目錄遷移目標重複，已保留原檔")
		}
		targets[key] = true
		for _, other := range manager.jobs {
			if other.ID != record.ID && other.Layout == 1 && strings.EqualFold(other.Folder, move.Folder) {
				return errors.New("下載目錄遷移目標已由其他分集使用，已保留原檔")
			}
		}
		if !nativeDownloadNamedFolder(planned) {
			return errors.New("下載目錄遷移路徑無效")
		}
	}
	for _, move := range moves {
		record := manager.jobs[move.ID]
		previous := record.nativeDownloadJob
		previous.Layout, previous.Folder = 0, move.From
		next := record.nativeDownloadJob
		next.Layout, next.Folder = 1, move.Folder
		source, target := manager.jobDirectory(previous), manager.jobDirectory(next)
		if err := manager.safeDownloadDirectory(source); err != nil {
			return err
		}
		if err := manager.safeDownloadDirectory(target); err != nil {
			return err
		}
		if _, err := os.Lstat(source); err == nil {
			if _, err := os.Lstat(target); !os.IsNotExist(err) {
				return errors.New("下載目錄遷移目標已存在，已保留兩份資料")
			}
			if err := os.MkdirAll(filepath.Dir(target), 0700); err != nil {
				return err
			}
			if err := os.Rename(source, target); err != nil {
				return err
			}
		} else if !os.IsNotExist(err) {
			return err
		}
		record.Layout, record.Folder = 1, move.Folder
		if move.Entry != "" {
			record.File = nativeDownloadEntry(next, move.Entry)
		}
		if move.Publish && move.Entry != "" {
			if _, err := manager.publishDownload(next, move.Entry); err != nil {
				if !os.IsNotExist(err) {
					return err
				}
				record.State, record.Error = "failed", "本機檔案遺失，請重新下載"
			}
		}
	}
	records := make([]nativeDownloadRecord, 0, len(manager.jobs))
	for _, record := range manager.jobs {
		records = append(records, *record)
	}
	sort.Slice(records, func(i, j int) bool { return records[i].ID < records[j].ID })
	data, err = json.Marshal(records)
	if err != nil {
		return err
	}
	if err = saveNativeDownloadIndex(filepath.Join(manager.root, "index.json"), data); err != nil {
		return err
	}
	return os.Remove(journal)
}
