{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/backups" -}}
{{- range . }}{{ if eq .Key "RESTIC_PASSWORD" }}{{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
