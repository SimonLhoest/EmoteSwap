package main

import (
	"encoding/base64"
	"encoding/json"
	"strings"
)

func appHTML(token string) string {
	page, _ := assets.ReadFile("assets/app.html")
	script, _ := assets.ReadFile("assets/app.js")
	brand, _ := assets.ReadFile("assets/brand.png")
	catalogJSON, _ := json.Marshal(catalog)
	template := strings.Replace(string(page), "@@SCRIPT@@", string(script), 1)
	return strings.NewReplacer("@@TOKEN@@", token, "@@CATALOG@@", string(catalogJSON), "@@BRAND@@", base64.StdEncoding.EncodeToString(brand)).Replace(template)
}
