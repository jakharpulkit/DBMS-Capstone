# Deploying the website

You need two things: a MySQL host that allows triggers, stored procedures and functions (this project uses all three), and a host for the Node app.

## 1. Database (Aiven for MySQL, Developer tier)
1. Create an Aiven account, then a MySQL service on the Developer plan (about $5/month when I checked; Aiven's free MySQL tier has been retired).
2. From the service page copy Host, Port, User, Password and Database name (usually `defaultdb`).
3. Load the schema into that existing database, from the main project folder:
   `mysql -h HOST -P PORT -u avnadmin -p --ssl-mode=REQUIRED defaultdb -e "source personal_finance_db_hosted.sql"`
   (Do not use `personal_finance_db.sql` here, and skip `demo_queries.sql`: both assume a database called personal_finance_db.)

Free MySQL options I checked and ruled out: TiDB (no triggers, procedures or functions) and Clever Cloud's free plan (no triggers or functions, 10 MB).

## 2. App (Render web service)
1. Put the contents of the `website` folder in a GitHub repo (`server.js` and `package.json` at the top level). Do not commit `.env`.
2. On Render: New > Web Service > pick the repo. Build command `npm install`, start command `npm start`.
3. Environment variables:
   `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` (from Aiven), `DB_SSL=true`, `NODE_ENV=production`, and `JWT_SECRET` = a long random string.
4. Deploy, open the Render URL, and log in with `riya@example.com` / `Riya@123`.

Render's free web services go to sleep when idle (check their pricing page for the current rules), so open the site a minute before showing it.

## No budget? Demo locally
`npm start` on your laptop with the local database works exactly the same and is fine for most vivas.
