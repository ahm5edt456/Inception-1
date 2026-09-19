FROM alpine:3.23

RUN apk update && apk add --no-cache \
    php83 \
    php83-fpm \
    php83-mysqli \
    php83-curl \
    php83-dom \
    php83-exif \
    php83-fileinfo \
    php83-mbstring \
    php83-openssl \
    php83-xml \
    php83-zip \
    php83-iconv \
    php83-phar \
    curl \
    mariadb-client \
    tar \
    bash

RUN ln -s /usr/bin/php83 /usr/bin/php

RUN mkdir -p /run/php

RUN mkdir -p /var/www/ \
    && curl -O https://wordpress.org/latest.tar.gz \
    && tar -xzf latest.tar.gz -C /var/www/ \
    && rm latest.tar.gz \
    && chown -R nobody:nobody /var/www/wordpress

RUN curl -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \
    && chmod +x wp-cli.phar \
    && mv wp-cli.phar /usr/local/bin/wp

COPY conf/www.conf /etc/php83/php-fpm.d/www.conf

COPY tools/we-setup.sh /usr/local/bin/we-setup.sh

RUN chmod +x /usr/local/bin/we-setup.sh

WORKDIR /var/www/wordpress

EXPOSE 9000

ENTRYPOINT ["/usr/local/bin/we-setup.sh"]
