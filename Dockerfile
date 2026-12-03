# Free all-in-one deploy: the website and its own MariaDB in one container.
# The database is rebuilt from personal_finance_db.sql every time the container starts.
FROM node:20-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY website/package*.json ./
RUN npm install --omit=dev
COPY website/ ./
COPY personal_finance_db.sql /app/db.sql
COPY start.sh /start.sh
RUN sed -i 's/\r$//' /start.sh && chmod +x /start.sh
ENV NODE_ENV=production DB_HOST=127.0.0.1 DB_USER=app DB_PASSWORD=app DB_NAME=personal_finance_db
CMD ["/start.sh"]
