# -*- coding: utf-8 -*-
import sys, json
sys.stdout.reconfigure(encoding='utf-8')

def patch(path, old, new, count=1):
    with open(path, 'r', encoding='utf-8') as f:
        text = f.read()
    n = text.count(old)
    assert n == count, f'{path}: anchor count {n} != {count}'
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text.replace(old, new))
    print(f'OK {path}')

# native\core\app_covers.go
p = r'native\core\app_covers.go'
patch(p, '\t"encoding/hex"\n', '\t"encoding/base64"\n\t"encoding/hex"\n')
patch(p, '\tdigest := sha256.Sum256([]byte(source + "\\x00" + drama.Cover + "\\x00" + referer))\n\tkey := hex.EncodeToString(digest[:])\n',
      '\tkey := nativeCoverKey(source, drama.Cover, referer)\n')
patch(p, 'func (cache *nativeCoverCache) prune(keep string) {',
'''func nativeCoverKey(source, cover, referer string) string {
\tdigest := sha256.Sum256([]byte(source + "\\x00" + cover + "\\x00" + referer))
\treturn hex.EncodeToString(digest[:])
}

func (cache *nativeCoverCache) coverSyncFetch(ctx context.Context, drama nativeDrama) (map[string]any, error) {
\tdrama.Cover = repairLegacyCoverURL(drama)
\taddress, err := url.Parse(drama.Cover)
\tif err != nil || !validNativeCoverURL(address) {
\t\treturn map[string]any{"found": false}, nil
\t}
\tsource := canonicalProviderSource(drama.Source)
\tif source == "" {
\t\tsource = sourceFromDramaID(drama.ID)
\t}
\treferer := nativeCoverReferer(cache.downloader, source, drama.Cover)
\tkey := nativeCoverKey(source, drama.Cover, referer)
\tpath := filepath.Join(cache.directory, key+".img")
\tcache.mu.Lock()
\tif entry, found := cache.entries[key]; found {
\t\tif info, err := os.Stat(path); err == nil && info.Mode().IsRegular() && info.Size() == entry.size {
\t\t\tentry.usedAt = time.Now()
\t\t\tcache.entries[key] = entry
\t\t\tcache.mu.Unlock()
\t\t\tdata, readErr := os.ReadFile(path)
\t\t\tif readErr != nil || len(data) > 560<<10 {
\t\t\t\treturn map[string]any{"found": false}, nil
\t\t\t}
\t\t\treturn map[string]any{"found": true, "size": len(data), "data": base64.StdEncoding.EncodeToString(data)}, nil
\t\t}
\t\tcache.size -= cache.entries[key].size
\t\tdelete(cache.entries, key)
\t}
\tcache.mu.Unlock()
\tloaded, loadErr := cache.load(ctx, drama, false)
\tif loadErr != nil {
\t\treturn map[string]any{"found": false}, nil
\t}
\tdata, readErr := os.ReadFile(loaded)
\tif readErr != nil || len(data) > 560<<10 {
\t\treturn map[string]any{"found": false}, nil
\t}
\treturn map[string]any{"found": true, "size": len(data), "data": base64.StdEncoding.EncodeToString(data)}, nil
}

func (cache *nativeCoverCache) coverSyncInstall(drama nativeDrama, data []byte) (map[string]any, error) {
\tif !nativeIsCoverImage(data) || len(data) > nativeCoverMaxBytes {
\t\treturn nil, errors.New("海報資料無效")
\t}
\tdrama.Cover = repairLegacyCoverURL(drama)
\tsource := canonicalProviderSource(drama.Source)
\tif source == "" {
\t\tsource = sourceFromDramaID(drama.ID)
\t}
\treferer := nativeCoverReferer(cache.downloader, source, drama.Cover)
\tkey := nativeCoverKey(source, drama.Cover, referer)
\tpath := filepath.Join(cache.directory, key+".img")
\tif err := writeNativeCacheFile(path, data); err != nil {
\t\treturn nil, err
\t}
\tcache.mu.Lock()
\tdefer cache.mu.Unlock()
\tcache.size -= cache.entries[key].size
\tnow := time.Now()
\tcache.entries[key] = nativeCoverEntry{size: int64(len(data)), updatedAt: now, usedAt: now}
\tcache.size += int64(len(data))
\tcache.prune(key)
\treturn map[string]any{"key": key, "size": len(data)}, nil
}

func (cache *nativeCoverCache) prune(keep string) {''')

# native\core\app_dispatch_media.go
p = r'native\core\app_dispatch_media.go'
patch(p, 'import "context"',
      'import (\n\t"context"\n\t"encoding/base64"\n\t"errors"\n)')
patch(p, '\tcase "cover":\n\t\tvalue, err := engine.loadCover(ctx, input.Drama, input.Force)\n\t\treturn value, true, err',
'''\tcase "cover":
\t\tvalue, err := engine.loadCover(ctx, input.Drama, input.Force)
\t\treturn value, true, err
\tcase "coverSyncFetch":
\t\tvalue, err := engine.covers.coverSyncFetch(ctx, input.Drama)
\t\treturn value, true, err
\tcase "coverSyncInstall":
\t\tdata, decodeErr := base64.StdEncoding.DecodeString(input.CoverData)
\t\tif decodeErr != nil {
\t\t\treturn nil, true, errors.New("海報資料解析失敗")
\t\t}
\t\tvalue, err := engine.covers.coverSyncInstall(input.Drama, data)
\t\treturn value, true, err''')

# native\core\app_runtime.go
p = r'native\core\app_runtime.go'
patch(p, '\tForce               bool                      `json:"force"`\n}',
      '\tForce               bool                      `json:"force"`\n\tCoverData             string                    `json:"coverData"`\n}')

# native\core\app_lan_http.go
p = r'native\core\app_lan_http.go'
patch(p, '"media/catalog", "media/prepare",', '"media/catalog", "covers/fetch", "media/prepare",')

# scripts\native_actions.json
p = r'scripts\native_actions.json'
patch(p, '    "cover": [\n      "drama"\n    ],',
      '    "cover": [\n      "drama"\n    ],\n    "coverSyncFetch": [\n      "drama"\n    ],\n    "coverSyncInstall": [\n      "drama"\n    ],')
print('go done')
