package core

import (
	"context"
	"errors"
	"strings"
)

const nativeBatchSearchDownloadLimit = 20
const nativeBatchSearchPageLimit = 3

type nativeBatchSearchDownloadResult struct {
 Added    int      `json:"added"`
 Dramas   int      `json:"dramas"`
 Pages    int      `json:"pages"`
 Failed   []string `json:"failed,omitempty"`
 Warnings []string `json:"warnings,omitempty"`
}

func (engine *nativeEngine) nativeBatchSearchDownload(ctx context.Context, input nativeInput) (nativeBatchSearchDownloadResult, error) {
 source := canonicalProviderSource(input.Source)
 if !isHuangguoProviderSource(source) {
  return nativeBatchSearchDownloadResult{}, errNativeBuildSource
 }
 adapter, ok := nativeProviderForSource(source)
 if !ok || adapter.search == nil {
  return nativeBatchSearchDownloadResult{}, errors.New("此站源不支援在線搜索批量下載")
 }
 query := strings.TrimSpace(input.Query)
 if query == "" {
  return nativeBatchSearchDownloadResult{}, errors.New("請先輸入搜索關鍵詞")
 }
 result := nativeBatchSearchDownloadResult{Failed: []string{}, Warnings: []string{}}
 seen := map[string]bool{}
 dramas := []nativeDrama{}
 pages := 0
 for page := 1; page <= nativeBatchSearchPageLimit && len(dramas) < nativeBatchSearchDownloadLimit; page++ {
  searchPage, err := adapter.search(ctx, engine, query, page)
  pages = page
  if err != nil {
   if page == 1 {
    return result, err
   }
   result.Warnings = append(result.Warnings, err.Error())
   break
  }
  if strings.TrimSpace(searchPage.Warning) != "" {
   result.Warnings = append(result.Warnings, searchPage.Warning)
  }
  for _, drama := range searchPage.Items {
   normalized := nativeNormalize(drama)
   if normalized.ID == "" || seen[normalized.ID] {
    continue
   }
   seen[normalized.ID] = true
   dramas = append(dramas, normalized)
   if len(dramas) >= nativeBatchSearchDownloadLimit {
    break
   }
  }
  if !searchPage.HasMore {
   break
  }
 }
 if len(dramas) == 0 {
  return result, errors.New("搜索沒有返回可下載的劇集")
 }
 for _, drama := range dramas {
  if err := ctx.Err(); err != nil {
   return result, err
  }
  _, chapters, err := engine.downloader.GetHuangguoChapters(ctx, source, drama.SourceID)
  if err != nil {
   result.Failed = append(result.Failed, drama.Title)
   continue
  }
  if len(chapters) == 0 {
   result.Failed = append(result.Failed, drama.Title)
   continue
  }
  entries := make([]nativeDownloadEpisode, 0, len(chapters))
  for index, chapter := range chapters {
   entries = append(entries, nativeDownloadEpisode{Chapter: chapter, Index: index + 1})
  }
  added, err := engine.downloads.enqueueContext(ctx, nativeInput{
   Source:  source,
   Drama:   drama,
   Entries: entries,
   Quality: input.Quality,
   Force:   input.Force,
  })
  if err != nil {
   result.Failed = append(result.Failed, drama.Title)
   continue
  }
  result.Added += added
 }
 result.Dramas = len(dramas)
  result.Pages = pages
 if result.Added == 0 {
  return result, errors.New("批量下載沒有成功加入任何劇集")
 }
 return result, nil
}



