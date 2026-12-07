package core

import (
	"context"
	"errors"
)

func (engine *nativeEngine) nativeCatalogAction(ctx context.Context, input nativeInput) (any, bool, error) {
	switch input.Action {
	case "cancelRead":
		engine.cancelRead(input)
		return true, true, nil
	case "recommendations":
		value, err := engine.nativeRecommendations(ctx, input)
		return value, true, err
	case "cachedRecommendations":
		value, err := engine.cachedRecommendations(input.Category)
		return value, true, err
	case "rankingBoards":
		boards := []rankingBoard{}
		for _, board := range rankingBoards {
			if nativeSourceAvailable(board.Source) {
				boards = append(boards, board)
			}
		}
		return map[string]any{"items": boards}, true, nil
	case "rankings":
		value, err := engine.nativeRanking(ctx, input)
		return value, true, err
	case "suggestions":
		items, err := engine.suggestions(ctx, input.Query)
		return map[string]any{"items": items}, true, err
	case "catalog":
		value, err := engine.nativeCatalog(ctx, input)
		return value, true, err
	case "cached":
		if !validNativeCategory(canonicalProviderSource(input.Source), input.Category) {
			return nil, true, errors.New("内容分类无效")
		}
		if input.Command == "movieProgress" && isMovieCatalogSource(input.Source) && validNativeRead(input) {
			return nativeCatalogResult{Items: engine.movieCatalogProgress(input, nil), Page: 1}, true, nil
		}
		return engine.nativeCached(nativeCatalogKey(input.Source, input.Category)), true, nil
	case "categories":
		items, err := engine.nativeCategories(ctx, input.Source, input.Force)
		return map[string]any{"items": items}, true, err
	case "sourceStatus":
		return engine.sourceStatus(input.Source), true, nil
	case "sourceJob":
		value, err := engine.startSourceTask(input.Source, input.Command, input.Drama)
		return value, true, err
	case "cancelSourceJob":
		return engine.cancelSourceTask(input.Source), true, nil
	default:
		return nil, false, nil
	}
}
