{{- /* Renders /etc/webgooh-stacks/cronicle-sync.env from droplet-deploy prod /cronicle-sync for the Cronicle plan step of /usr/local/bin/deploy-stacks, which sources it with bash. Fixed key order and single quotes keep the file stable. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/cronicle-sync" -}}
{{- range . }}{{ if eq .Key "CRONICLE_API_KEY" }}CRONICLE_API_KEY='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "NOTIFY_EMAIL" }}NOTIFY_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
