{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/jobs" -}}
{{- range . }}{{ if eq .Key "SMTP_USER" }}SMTP_USER='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "SMTP_PASS" }}SMTP_PASS='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "MAIL_FROM" }}MAIL_FROM='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "NOTIFY_EMAIL" }}NOTIFY_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
