package main

import (
	"os"
	"testing"
)

func TestLocalTemplate(t *testing.T) {
	if output := os.Getenv("EMOTESWAP_TEST_HTML"); output != "" {
		must(t, os.WriteFile(output, []byte(appHTML(guid())), 0600))
	}
}
