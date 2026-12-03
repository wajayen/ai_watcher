package core

import "errors"

func validateNativeInput(input nativeInput) error {
	if len(input.Action) > 48 || len(input.Command) > 64 || len(input.Source) > 128 ||
		len(input.Category) > 512 || len(input.Query) > 2048 || len(input.Board) > 256 ||
		len(input.Directory) > 32768 || len(input.Rules) > 512<<10 || len(input.URL) > 8192 ||
		len(input.Session) > 128 || len(input.JobID) > 256 || len(input.JobIDs) > 5000 ||
		len(input.ExpectedVersions) > 5000 || len(input.Entries) > 5000 || len(input.LAN) > nativeLANLimit {
		return errors.New("request field limit exceeded")
	}
	drama := input.Drama
	if len(drama.ID) > 1024 || len(drama.Source) > 128 || len(drama.SourceID) > 512 ||
		len(drama.Title) > 2048 || len(drama.Description) > 128<<10 || len(drama.Cover) > 16384 ||
		len(drama.Category) > 512 || len(drama.Heat) > 128 || len(drama.Views) > 128 ||
		len(drama.OnlineDate) > 128 || len(drama.ReleaseStatus) > 256 || len(drama.Tags) > 256 {
		return errors.New("request drama limit exceeded")
	}
	for _, tag := range drama.Tags {
		if len(tag) > 512 {
			return errors.New("request tag limit exceeded")
		}
	}
	chapter := input.Chapter
	if len(chapter.ID) > 4096 || len(chapter.Source) > 128 || len(chapter.Title) > 2048 ||
		len(chapter.VideoURL) > 16384 || len(chapter.CurrentEpisode) > 4096 ||
		len(chapter.PageURL) > 8192 || len(chapter.Referer) > 8192 ||
		input.Page < 0 || input.Page > 1_000_000 || input.Index < 0 || input.Index > 100_000 ||
		input.Quality < 0 || input.Quality > 100 || input.Sequence < 0 ||
		input.StartMS < 0 || input.DurationMS < 0 {
		return errors.New("request chapter or range limit exceeded")
	}
	return nil
}
