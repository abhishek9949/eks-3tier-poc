# Alpine's own nginx package: it gets security fixes sooner than the prebuilt nginx images.
FROM alpine:3.25
RUN apk upgrade --no-cache && apk add --no-cache nginx
COPY nginx.conf /etc/nginx/nginx.conf
COPY public /srv/www
USER 10001
EXPOSE 8080
STOPSIGNAL SIGQUIT
CMD ["nginx", "-e", "stderr", "-g", "daemon off;"]
