import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\provider_direct_video.go")
s = p.read_text(encoding="utf-8")

old = '''		cover := covers[id]
		if cover == "" {
			for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {
				for _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {
					cover = providerCoverAddress(extractAttr(image, attr), site.base)
					if cover != "" {
						break
					}
				}
				if cover != "" {
					covers[id] = cover
					break
				}
			}
		}'''
new = '''		cover := covers[id]
		if cover == "" {
			for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {
				if strings.Contains(strings.ToLower(image), "placeholder") {
					continue
				}
				for _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {
					candidate := providerCoverAddress(extractAttr(image, attr), site.base)
					if candidate != "" && !strings.Contains(strings.ToLower(candidate), "placeholder") {
						cover = candidate
						break
					}
				}
			}
			if cover != "" {
				covers[id] = cover
			}
		}'''
assert old in s
s = s.replace(old, new, 1)

old2 = '''func directVideoDetailCover(body, page string) string {
	for _, tag := range coverMetaTag.FindAllString(body, -1) {
		switch strings.ToLower(extractAttr(tag, "property", "name")) {
		case "og:image", "og:image:secure_url", "twitter:image", "twitter:image:src":
			if address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {
				return address
			}
		}
	}
	return ""
}'''
new2 = '''func directVideoDetailCover(body, page string) string {
	for _, tag := range coverMetaTag.FindAllString(body, -1) {
		switch strings.ToLower(extractAttr(tag, "property", "name")) {
		case "og:image", "og:image:secure_url", "twitter:image", "twitter:image:src":
			if address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {
				return address
			}
		}
	}
	for _, image := range reDirectVideoImage.FindAllString(body, -1) {
		lowerImage := strings.ToLower(image)
		if !strings.Contains(lowerImage, "poster-preload") && !strings.Contains(lowerImage, "fifu-featured") {
			continue
		}
		for _, attr := range []string{"data-src", "src"} {
			if address := providerCoverAddress(extractAttr(image, attr), page); address != "" {
				return address
			}
		}
	}
	return ""
}'''
assert old2 in s
s = s.replace(old2, new2, 1)
p.write_text(s, encoding="utf-8")
print("cover patch ok")
