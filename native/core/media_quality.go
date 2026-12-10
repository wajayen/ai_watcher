package core

func nativeQualityPreferred(candidate, current, requested int) bool {
	if candidate == current {
		return false
	}
	if requested <= 0 {
		return candidate > current
	}
	if candidate <= 0 {
		return false
	}
	if current <= 0 {
		return true
	}
	candidateFits, currentFits := candidate <= requested, current <= requested
	if candidateFits != currentFits {
		return candidateFits
	}
	if candidateFits {
		return candidate > current
	}
	return candidate < current
}
