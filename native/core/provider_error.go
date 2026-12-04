package core

import (
	"errors"
	"fmt"
)

type nativeProviderError struct {
	source    string
	operation string
	cause     error
}

func (failure *nativeProviderError) Error() string {
	return failure.cause.Error()
}

func (failure *nativeProviderError) Unwrap() error {
	return failure.cause
}

func newNativeProviderError(source, operation string, cause error) error {
	if cause == nil {
		return nil
	}
	var existing *nativeProviderError
	if errors.As(cause, &existing) {
		return cause
	}
	return &nativeProviderError{source: source, operation: operation, cause: fmt.Errorf("%w", cause)}
}
