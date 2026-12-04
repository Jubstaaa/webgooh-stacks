{{- /* Renders /opt/cloudflared/.env from droplet-deploy prod /cloudflared: the token of the webgooh-admin tunnel, in the format of the hand-written file it replaces, so the first render is byte-identical. */ -}}
{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/cloudflared" -}}
{{- range . }}{{ if eq .Key "TUNNEL_TOKEN" }}TUNNEL_TOKEN={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
