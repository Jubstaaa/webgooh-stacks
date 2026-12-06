{{- /* Renders /opt/standup-mr/.env from standup-mr prod /. Keys are listed explicitly so the file keeps the order of the hand-written .env it replaced (byte-identical on first render, so env-reload does not recreate the container). */ -}}
{{- with listSecrets "1a24fd4b-984c-4e2a-a2de-e4e31c0f4104" "prod" "/" -}}
{{- range . }}{{ if eq .Key "PUBLIC_URL" }}PUBLIC_URL={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "ENCRYPTION_KEY" }}ENCRYPTION_KEY={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GITHUB_CLIENT_ID" }}GITHUB_CLIENT_ID={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GITHUB_CLIENT_SECRET" }}GITHUB_CLIENT_SECRET={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GITHUB_APP_SLUG" }}GITHUB_APP_SLUG={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GITLAB_CLIENT_ID" }}GITLAB_CLIENT_ID={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GITLAB_CLIENT_SECRET" }}GITLAB_CLIENT_SECRET={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "BLOCKED_ADDRESSES" }}BLOCKED_ADDRESSES={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "BETTER_AUTH_SECRET" }}BETTER_AUTH_SECRET={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "GLITCHTIP_DSN" }}GLITCHTIP_DSN={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
