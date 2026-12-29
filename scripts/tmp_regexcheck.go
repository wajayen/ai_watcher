package main

import (
	"fmt"
	"os"
	"regexp"
)

func main() {
	b, _ := os.ReadFile(`C:\ai\code\ai_watcher\scripts\tmp_hanime1_410089.html`)
	re := regexp.MustCompile(`(?i)https://vdownload\.hembed\.com/\d+-\d+p\.mp4\?secure=[^"\s<>\\]+`)
	fmt.Println(len(re.FindAllString(string(b), -1)))
	re2 := regexp.MustCompile(`(?i)https://vdownload\.hembed\.com/\d+-\d+p\.mp4`)
	fmt.Println(len(re2.FindAllString(string(b), -1)))
}
