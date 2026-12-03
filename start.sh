#!/bin/sh
set -e
mkdir -p /run/mysqld /var/lib/mysql
chown -R mysql:mysql /run/mysqld /var/lib/mysql
mariadb-install-db --user=mysql --datadir=/var/lib/mysql --skip-test-db > /dev/null
mariadbd --user=mysql --bind-address=127.0.0.1 --innodb-buffer-pool-size=32M \
         --performance-schema=OFF --max-connections=20 > /tmp/mariadb.log 2>&1 &
for i in $(seq 1 60); do mariadb-admin ping --silent && break; sleep 1; done
mariadb -e "CREATE USER 'app'@'127.0.0.1' IDENTIFIED BY 'app'; CREATE USER 'app'@'localhost' IDENTIFIED BY 'app';
            GRANT ALL ON personal_finance_db.* TO 'app'@'127.0.0.1'; GRANT ALL ON personal_finance_db.* TO 'app'@'localhost';"
mariadb < /app/db.sql
exec node server.js
