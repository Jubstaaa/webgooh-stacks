{{- with listSecrets "818c605f-e296-4dc9-86a7-69e2db1ef9f6" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
