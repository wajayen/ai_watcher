package core

import (
	"encoding/json"
	"regexp"
	"strings"
)

var diagnosticQuoted = regexp.MustCompile(`(?i)(["'](?:authorization|cookie|set-cookie|token|password|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)["']\s*[:=]\s*)(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')`)
var diagnosticHeaders = regexp.MustCompile(`(?i)\b(authorization|proxy-authorization|cookie|set-cookie)\s*[:=][^\r\n]*`)
var diagnosticFields = regexp.MustCompile(`(?i)\b(token|password|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[:=]\s*[^\s,;&}\]]+`)
var diagnosticAuth = regexp.MustCompile(`(?i)\b(Bearer|Basic)\s+[^\s,"';]+`)
var diagnosticCamel = regexp.MustCompile(`([a-z])([A-Z])`)
var diagnosticSensitive = regexp.MustCompile(`(?i)(^|[_-])(authorization|cookie|set_cookie|token|password|secret|api_key|access_token|refresh_token)$`)

func redactDiagnosticText(input string) string {
	input = diagnosticQuoted.ReplaceAllString(input, `${1}"[redacted]"`)
	input = diagnosticHeaders.ReplaceAllString(input, `${1}=[redacted]`)
	input = diagnosticFields.ReplaceAllString(input, `${1}=[redacted]`)
	return diagnosticAuth.ReplaceAllString(input, `${1} [redacted]`)
}

func redactDiagnosticValue(input any, depth int) any {
	if depth > 12 {
		return "[redacted depth]"
	}
	switch value := input.(type) {
	case map[string]any:
		for key, field := range value {
			normalized := strings.ReplaceAll(diagnosticCamel.ReplaceAllString(key, `${1}_${2}`), "-", "_")
			if diagnosticSensitive.MatchString(normalized) {
				value[key] = "[redacted]"
			} else {
				value[key] = redactDiagnosticValue(field, depth+1)
			}
		}
	case []any:
		for index, field := range value {
			value[index] = redactDiagnosticValue(field, depth+1)
		}
	case string:
		return redactDiagnosticText(value)
	}
	return input
}

func redactDiagnosticString(input string) string {
	var document any
	if json.Unmarshal([]byte(input), &document) == nil {
		if _, text := document.(string); !text {
			if encoded, err := json.Marshal(redactDiagnosticValue(document, 0)); err == nil {
				return string(encoded)
			}
		}
	}
	if strings.Contains(input, "\n") {
		lines := strings.Split(input, "\n")
		for index, line := range lines {
			lines[index] = redactDiagnosticString(line)
		}
		return strings.Join(lines, "\n")
	}
	return redactDiagnosticText(input)
}
