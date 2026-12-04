{{- with listSecrets "3c55dcdf-28ac-42a3-a7a5-e577c2035bed" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
