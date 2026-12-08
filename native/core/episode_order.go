package core

import (
	"crypto/sha256"
	"encoding/hex"
	"strconv"
	"strings"
)

func stampNativeEpisodeOrder(drama string, chapters []Chapter) {
	identities := make([]string, len(chapters))
	for index, chapter := range chapters {
		identities[index] = chapter.ID
		if chapter.ID == "" {
			identities[index] = "number:" + strconv.Itoa(chapterEpisodeNumber(chapter, index+1))
		}
	}
	digest := sha256.Sum256([]byte(drama + "\x00" + strings.Join(identities, "\x00")))
	revision := hex.EncodeToString(digest[:])
	for index := range chapters {
		chapters[index].SequenceCount = len(chapters)
		chapters[index].SequenceOrder = index + 1
		chapters[index].SequenceRevision = revision
	}
}
