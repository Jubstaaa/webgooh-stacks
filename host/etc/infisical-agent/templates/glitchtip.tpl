{{- with listSecrets "be5b13a2-8a84-4382-b81f-f31e84ae22f5" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
