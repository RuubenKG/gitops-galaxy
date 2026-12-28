# Frontend: static assets served by nginx.
# NOTE: nginx's server config is NOT baked in - it is mounted at runtime from
# the Helm-templated ConfigMap (templates/frontend-nginx-configmap.yaml), so the
# backend Service name resolves correctly in every namespace (dev/staging/prod).
FROM nginx:1.27-alpine

COPY index.html app.js style.css /usr/share/nginx/html/
COPY DooM.ttf Intermission.mp3 intermission.png /usr/share/nginx/html/

EXPOSE 80
