package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"

	core "duanjuapp/native/core"
)

type registrySource struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Status string `json:"status"`
}

type registryFile struct {
	Sources []registrySource `json:"sources"`
}

type healthStep struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	State      string `json:"state"`
	Message    string `json:"message"`
	Host       string `json:"host"`
	HTTPStatus int    `json:"httpStatus"`
	ElapsedMS  int64  `json:"elapsedMs"`
	CFRay      string `json:"cfRay"`
}

type healthReport struct {
	CheckedAt string       `json:"checkedAt"`
	State     string       `json:"state"`
	Sample    string       `json:"sample"`
	Steps     []healthStep `json:"steps"`
}

type statusReport struct {
	Source  string        `json:"source"`
	Running bool          `json:"running"`
	Stage   string        `json:"stage"`
	Error   string        `json:"error"`
	Health  *healthReport `json:"health"`
}

type envelope struct {
	OK    bool            `json:"ok"`
	Error string          `json:"error"`
	Code  string          `json:"code"`
	Data  json.RawMessage `json:"data"`
}

type outcome struct {
	Source string       `json:"source"`
	Name   string       `json:"name"`
	Stage  string       `json:"stage"`
	Error  string       `json:"error"`
	Health *healthReport `json:"health"`
}

func call(action, source, command string) (envelope, error) {
	req := fmt.Sprintf("{\"protocolVersion\":1,\"action\":%q,\"source\":%q", action, source)
	if command != "" {
		req += fmt.Sprintf(",\"command\":%q", command)
	}
	req += "}"
	var env envelope
	if err := json.Unmarshal([]byte(core.NativeRequest(req)), &env); err != nil {
		return env, err
	}
	return env, nil
}

func main() {
	if len(os.Args) < 3 {
		fmt.Fprintln(os.Stderr, "用法: healthcheck <目錄> <source_registry.json>")
		os.Exit(1)
	}
	dir, regPath := os.Args[1], os.Args[2]
	body, err := os.ReadFile(regPath)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	var reg registryFile
	if err := json.Unmarshal(body, &reg); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	initReq := fmt.Sprintf("{\"protocolVersion\":1,\"action\":\"initialize\",\"directory\":%q}", dir)
	var initEnv envelope
	if err := json.Unmarshal([]byte(core.NativeRequest(initReq)), &initEnv); err != nil || !initEnv.OK {
		fmt.Fprintln(os.Stderr, "initialize 失敗:", initEnv.Error, initEnv.Code)
		os.Exit(1)
	}
	var mu sync.Mutex
	var outcomes []outcome
	var wg sync.WaitGroup
	sem := make(chan struct{}, 3)
	for _, s := range reg.Sources {
		if s.Status != "active" {
			continue
		}
		sem <- struct{}{}
		wg.Add(1)
		go func(s registrySource) {
			defer wg.Done()
			defer func() { <-sem }()
			job, err := call("sourceJob", s.ID, "check")
			if err != nil || !job.OK {
				mu.Lock()
				outcomes = append(outcomes, outcome{Source: s.ID, Name: s.Name, Error: "任務啟動失敗: " + job.Error})
				mu.Unlock()
				return
			}
			deadline := time.Now().Add(210 * time.Second)
			var last statusReport
			for time.Now().Before(deadline) {
				st, err := call("sourceStatus", s.ID, "")
				if err != nil || !st.OK {
					break
				}
				if err := json.Unmarshal(st.Data, &last); err != nil {
					break
				}
				if !last.Running {
					break
				}
				time.Sleep(3 * time.Second)
			}
			mu.Lock()
			outcomes = append(outcomes, outcome{Source: s.ID, Name: s.Name, Stage: last.Stage, Error: last.Error, Health: last.Health})
			mu.Unlock()
		}(s)
	}
	wg.Wait()
	report := map[string]any{"generatedAt": time.Now().Format(time.RFC3339), "sources": outcomes}
	out, marshalErr := json.MarshalIndent(report, "", "  ")
	if marshalErr != nil {
		fmt.Fprintln(os.Stderr, marshalErr)
		os.Exit(1)
	}
	_ = os.WriteFile(filepath.Join(dir, "health_report.json"), out, 0600)
	fmt.Println(string(out))
}
