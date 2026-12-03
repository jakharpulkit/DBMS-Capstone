# Personal Finance Tracker (website)
Express + MySQL backend, plain HTML/JS frontend (no build step). It calls the stored procedures and views from `personal_finance_db.sql`.

1. Load the database once, from the main project folder (the one that contains `personal_finance_db.sql`): `mysql -u root -p -e "source personal_finance_db.sql"`
2. In this folder: `npm install`, copy `.env.example` to `.env` and set `DB_PASSWORD`
3. `npm start`, then open http://localhost:3000

Logins: `riya@example.com` / `Riya@123`, `kabir@example.com` / `Kabir@123`, `admin@financetracker.com` / `Admin@123`.
Seeded SHA-256 passwords are upgraded to bcrypt on first login; new registrations use bcrypt.
"Generate due entries" on the Recurring tab runs `sp_process_recurring(CURDATE())` for all users.
