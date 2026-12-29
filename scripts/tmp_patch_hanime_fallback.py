import pathlib
f = pathlib.Path(r'C:\ai\code\ai_watcher\native\core\provider_direct_video.go')
s = f.read_text(encoding='utf-8')

old_struct = '\tdetailPath func(id string) string\n\n\tcatalogID string'
new_struct = '\tdetailPath func(id string) string\n\n\tfallbackPage func(id string) string\n\n\tcatalogID string'
assert s.count(old_struct) == 1, 'struct anchor not found'
s = s.replace(old_struct, new_struct)

old_site = '\t\tdetailPath: func(id string) string { return "/download?v=" + id },\n'
new_site = '\t\tdetailPath: func(id string) string { return "/download?v=" + id },\n\t\tfallbackPage: func(id string) string { return "/watch?v=" + id },\n'
assert s.count(old_site) == 1, 'site anchor not found'
s = s.replace(old_site, new_site)

old_branch = '\tif site.detailPath != nil {\n\t\tpage := site.base + site.detailPath(sourceID)\n\t\tbody, err := site.fetchWithMirrors(ctx, d, page)\n\t\treturn page, body, err\n\t}'
new_branch = '\tif site.detailPath != nil {\n\t\tpage := site.base + site.detailPath(sourceID)\n\t\tbody, err := site.fetchWithMirrors(ctx, d, page)\n\t\tif err == nil && (site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0) {\n\t\t\treturn page, body, nil\n\t\t}\n\t\tif site.fallbackPage != nil {\n\t\t\tfallback := site.base + site.fallbackPage(sourceID)\n\t\t\tfallbackBody, fallbackErr := d.fetchProviderText(ctx, fallback, site.base+"/")\n\t\t\tif fallbackErr == nil && len(siteMediaURLMatches(site, fallbackBody)) > 0 {\n\t\t\t\treturn fallback, fallbackBody, nil\n\t\t\t}\n\t\t}\n\t\treturn page, body, err\n\t}'
assert s.count(old_branch) == 1, 'branch anchor not found'
s = s.replace(old_branch, new_branch)
f.write_text(s, encoding='utf-8')
print('patched ok')