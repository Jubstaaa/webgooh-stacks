{{- /* Renders /opt/proxy/proxy.env from droplet-deploy prod /proxy. Keys are listed explicitly so the file keeps a stable order and single-quoted values; a change triggers deploy-proxy apply-env. OPS_USER_n_* are the operator accounts both Beszel and Cronicle use. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/proxy" -}}
{{- range . }}{{ if eq .Key "OPS_USER_1_EMAIL" }}OPS_USER_1_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_1_USERNAME" }}OPS_USER_1_USERNAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_1_FULL_NAME" }}OPS_USER_1_FULL_NAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_2_EMAIL" }}OPS_USER_2_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_2_USERNAME" }}OPS_USER_2_USERNAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_2_FULL_NAME" }}OPS_USER_2_FULL_NAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_3_EMAIL" }}OPS_USER_3_EMAIL='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_3_USERNAME" }}OPS_USER_3_USERNAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "OPS_USER_3_FULL_NAME" }}OPS_USER_3_FULL_NAME='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
