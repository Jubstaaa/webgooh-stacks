{{- /* Renders /etc/webgooh-jobs.env from droplet-deploy prod /jobs, read by notify-failure@.service to mail a failed systemd job through Brevo. Fixed key order and single quotes keep the file stable. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/jobs" -}}
{{- range . }}{{ if eq .Key "SMTP_USER" }}SMTP_USER='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "SMTP_PASS" }}SMTP_PASS='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "MAIL_FROM" }}MAIL_FROM='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "NOTIFY_EMAIL" }}NOTIFY_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
