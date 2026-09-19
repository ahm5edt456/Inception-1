FROM alpine:3.23

RUN apk add --no-cache nginx openssl

RUN mkdir -p /usr/www /etc/nginx/ssl \
    && chown -R nginx:www-data /usr/www /etc/nginx/ssl

COPY ./conf/nginx.conf /etc/nginx/nginx.conf

WORKDIR /

COPY ./tools/nginx-init.sh ./nginx-init.sh
RUN chmod +x ./nginx-init.sh

ENTRYPOINT ["./nginx-init.sh"]
