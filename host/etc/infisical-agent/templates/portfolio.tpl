{{- with listSecrets "c774343f-10ef-46c0-a305-bdd72818dbb1" "prod" "/" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
