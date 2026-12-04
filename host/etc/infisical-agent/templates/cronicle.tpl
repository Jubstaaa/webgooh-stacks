{{- /* Renders /opt/cronicle/.env from droplet-deploy prod /cronicle. Cronicle (pixl-server) maps CRONICLE_a__b to config path a/b at every start, so these replace the secrets that used to sit in compose and conf/config.json, and the two addresses this public repository does not show. Fixed key order and single quotes keep the file stable for env-reload's hash guard. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/cronicle" -}}
{{- range . }}{{ if eq .Key "CRONICLE_secret_key" }}CRONICLE_secret_key='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_oauth__client_secret" }}CRONICLE_oauth__client_secret='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_email_from" }}CRONICLE_email_from='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_mail_options__auth__user" }}CRONICLE_mail_options__auth__user='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "CRONICLE_mail_options__auth__pass" }}CRONICLE_mail_options__auth__pass='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "BRIEF_GH_TOKEN" }}BRIEF_GH_TOKEN='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
