# Personal Finance and Expense Tracking System
DBMS Capstone (Project 19). Database layer: schema, constraints, triggers, stored procedures, views and sample data.

## Files
The website is in the `website` folder (see `website/README.md`).

| File | What it is |
|---|---|
| `personal_finance_db.sql` | Run this first. Creates the database, 8 tables, 2 functions, 5 triggers, 4 procedures, 7 views, and loads sample data |
| `demo_queries.sql` | Run second. Reports, 12 advanced queries, and procedure/trigger demos |
| `er_diagram.png` | ER diagram (crow's foot) for your report |

## How to run
```
mysql -u root -p -e "source personal_finance_db.sql"
mysql -u root -p -t -e "source demo_queries.sql"
```
Or open each file in MySQL Workbench and run the whole script. Sections C and D of `demo_queries.sql` change data; re-run `personal_finance_db.sql` to reset.

Tested on MariaDB 10.11 with MySQL 8-compatible syntax (CHECK constraints, window functions, CTEs). I could not run it on MySQL itself here, so do one full run on your machine before submission.

Sample logins (seed data): `admin@financetracker.com` / `Admin@123` (ADMIN), `riya@example.com` / `Riya@123`, `kabir@example.com` / `Kabir@123`.

## How it covers the project statement
| Requirement | Where |
|---|---|
| Record income, expenses, categories | `transactions`, `categories` (each category is INCOME or EXPENSE) |
| Budgets | `budgets` (per user, per EXPENSE category, per month) + `sp_copy_budgets` |
| Recurring transactions | `recurring_transactions` + `sp_process_recurring` (catches up missed periods, stops at `end_date`) |
| Compare spending against budget limits | view `v_budget_status` (spent, remaining, used %, OK/WARNING/EXCEEDED) |
| Alert users on overspending | trigger `trg_txn_ai_budget_alert` writes to `alerts` when status gets worse |
| Monthly financial summaries | view `v_monthly_summary`, procedure `sp_monthly_report` |
| Category-wise expense reports | view `v_category_expense_report` (with % share of the month) |
| Savings analysis | view `v_savings_analysis` (savings rate, running total, change vs last month) |
| Roles (User / Admin) | `users.role`, view `v_admin_user_activity`, optional DB accounts at the end of the main script |

## Tables
`users`, `categories`, `payment_methods`, `recurring_transactions`, `transactions`, `budgets`, `alerts`, `transaction_audit`

## Design decisions (useful for the report and viva)
- **3NF.** A transaction's INCOME/EXPENSE type is not stored on `transactions`; it is derived from its category, which removes a transitive dependency. `alerts` has no `user_id` because the user is reachable through `budget_id`. Categories and payment methods are lookup tables.
- **Integrity in the database, not just the app.** CHECK constraints (amount > 0, budget month is the 1st, threshold 1 to 100), UNIQUE (one budget per user + category + month), FOREIGN KEYs (RESTRICT on categories/methods so history cannot be orphaned, CASCADE on user data), and a trigger that blocks budgets on INCOME categories.
- **Alerts fire only when status worsens** (OK to WARNING, WARNING to EXCEEDED), so one overspend does not create dozens of alerts.
- **Audit table has no foreign keys on purpose**, so log rows survive after the transaction is deleted.
- **Indexes** on `(user_id, txn_date)` and `(user_id, category_id, txn_date)` match the month-range queries every report uses.

## Known limitations (mention them before an examiner does)
- Alerts are raised on INSERT only. Editing a transaction is audited, and `v_budget_status` always shows the correct live status, but no new alert row is written.
- Monthly recurrence uses `DATE_ADD(... INTERVAL 1 MONTH)`, so a schedule that starts on the 31st drifts to the 28th after February.
- Passwords are stored as SHA-256 for the demo. A real application should use bcrypt or argon2 in the app layer.
