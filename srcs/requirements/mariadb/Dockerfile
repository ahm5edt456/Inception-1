FROM alpine:3.23

RUN apk add --no-cache mariadb mariadb-client && \
    rm -f /etc/my.cnf.d/mariadb-server.cnf

COPY conf/50-server.cnf /etc/my.cnf.d/

COPY tools/mariadb-init.sh /usr/local/bin/mariadb-init.sh

RUN chmod +x /usr/local/bin/mariadb-init.sh

EXPOSE 3306

ENTRYPOINT ["/usr/local/bin/mariadb-init.sh"]
