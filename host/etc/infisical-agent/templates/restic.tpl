{{- /* Renders /root/.config/restic/password from droplet-deploy prod /backups: the password of the restic repository rclone:spaces:webgooh-backups/restic. Without it no snapshot can be restored. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/backups" -}}
{{- range . }}{{ if eq .Key "RESTIC_PASSWORD" }}{{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
