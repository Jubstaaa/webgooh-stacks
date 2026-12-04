{{- with listSecrets "a29dd8c3-0dc9-4fae-8e7a-136855412bbe" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
