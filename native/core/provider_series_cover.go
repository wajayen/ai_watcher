package core

import (
	"html"
	"net/url"
	"path"
	"regexp"
	"strings"
)

var reSeriesCoverAttribute = regexp.MustCompile(`(?is)\s(data-src|data-original|data-lazy-src|src)\s*=\s*["']([^"']+)["']`)

func seriesImageCover(tag, pageURL string) string {
	attributes := map[string]string{}
	for _, match := range reSeriesCoverAttribute.FindAllStringSubmatch(tag, -1) {
		attributes[strings.ToLower(match[1])] = html.UnescapeString(match[2])
	}
	for _, name := range []string{"data-src", "data-original", "data-lazy-src", "src"} {
		if address := providerCoverAddress(attributes[name], pageURL); address != "" {
			return address
		}
	}
	return ""
}

func seriesMarkupCover(block, pageURL string) string {
	for _, tag := range reSeriesQImage.FindAllString(block, -1) {
		if address := seriesImageCover(tag, pageURL); address != "" {
			return address
		}
	}
	for _, match := range reSeriesQBackground.FindAllStringSubmatch(html.UnescapeString(block), -1) {
		if address := providerCoverAddress(match[1], pageURL); address != "" {
			return address
		}
	}
	return ""
}

func seriesDetailCover(body, pageURL, source, id string) string {
	if address := directVideoDetailCover(body, pageURL); address != "" {
		return address
	}
	if source == sourceDramaq {
		if address := providerCoverAddress(extractDramaqMeta(body, "thumbnailUrl"), pageURL); address != "" {
			return address
		}
	}
	identifier := path.Base(id)
	for _, tag := range reSeriesQImage.FindAllString(body, -1) {
		address := seriesImageCover(tag, pageURL)
		parsed, err := url.Parse(address)
		if err != nil || address == "" {
			continue
		}
		filename := path.Base(parsed.Path)
		if strings.TrimSuffix(filename, path.Ext(filename)) == identifier ||
			source == sourceDramaq && strings.EqualFold(extractAttr(tag, "itemprop"), "image") {
			return address
		}
	}
	return ""
}
