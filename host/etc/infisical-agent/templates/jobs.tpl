{{- /* Renders /etc/webgooh-jobs.env, read by notify-failure@.service to mail a failed systemd job through Brevo. The SMTP login and sender are in droplet-deploy prod /cronicle, the recipient NOTIFY_EMAIL in /cronicle-sync; both paths are named after the retired Cronicle. Fixed key order and single quotes keep the file stable. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/cronicle" -}}
{{- range . }}{{ if eq .Key "CRONICLE_mail_options__auth__user" }}SMTP_USER='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_mail_options__auth__pass" }}SMTP_PASS='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_email_from" }}MAIL_FROM='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/cronicle-sync" -}}
{{- range . }}{{ if eq .Key "NOTIFY_EMAIL" }}NOTIFY_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
