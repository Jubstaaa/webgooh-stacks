{{- with listSecrets "e9bc1324-9b45-4cb7-9d80-b00ad435259c" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
