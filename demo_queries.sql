/* =====================================================================
   PERSONAL FINANCE AND EXPENSE TRACKING SYSTEM  -  DEMO QUERIES
   Run AFTER personal_finance_db.sql.

   Users: 1 = Aarav (ADMIN), 2 = Riya, 3 = Kabir
   Sections C and D change data. To reset, re-run personal_finance_db.sql.
   ===================================================================== */
USE personal_finance_db;


/* =====================================================================
   A. PROJECT REPORTS (all built on views)
   ===================================================================== */

-- A1. Monthly financial summary (income, expense, savings, savings rate)
SELECT * FROM v_monthly_summary ORDER BY user_id, month;

-- A2. Category-wise expense report for Riya, November 2026
SELECT category, txn_count, total_spent, pct_of_month_expense
  FROM v_category_expense_report
 WHERE user_id = 2 AND month = '2026-11'
 ORDER BY total_spent DESC;

-- A3. Budget vs actual for Riya, November 2026
SELECT category, limit_amount, spent, remaining, used_pct, status
  FROM v_budget_status
 WHERE user_id = 2 AND month = '2026-11'
 ORDER BY used_pct DESC;

-- A4. Savings analysis for Riya (savings rate, running total, month-on-month change)
SELECT * FROM v_savings_analysis WHERE user_id = 2;

-- A5. Unread overspending alerts for Riya
SELECT alert_id, month, alert_type, message
  FROM v_user_alerts
 WHERE user_id = 2 AND is_read = 0
 ORDER BY alert_id;

-- A6. ADMIN: activity of every user on the platform
SELECT * FROM v_admin_user_activity;


/* =====================================================================
   B. ADVANCED QUERIES
   ===================================================================== */

-- B1. Top 3 expense categories per user per month (CTE + ROW_NUMBER)
WITH ranked AS (
    SELECT user_id, month, category, total_spent,
           ROW_NUMBER() OVER (PARTITION BY user_id, month ORDER BY total_spent DESC) AS rn
      FROM v_category_expense_report
)
SELECT user_id, month, rn AS rank_no, category, total_spent
  FROM ranked
 WHERE rn <= 3
 ORDER BY user_id, month, rn;

-- B2. Months where a user spent more than 70% of their income (GROUP BY + HAVING)
SELECT t.user_id,
       DATE_FORMAT(t.txn_date, '%Y-%m') AS month,
       SUM(CASE WHEN c.type = 'INCOME'  THEN t.amount ELSE 0 END) AS income,
       SUM(CASE WHEN c.type = 'EXPENSE' THEN t.amount ELSE 0 END) AS expense
  FROM transactions t
  JOIN categories c ON c.category_id = t.category_id
 GROUP BY t.user_id, DATE_FORMAT(t.txn_date, '%Y-%m')
HAVING expense > 0.7 * income
 ORDER BY t.user_id, month;

-- B3. Riya's spending by payment method, with a grand total row (WITH ROLLUP)
SELECT COALESCE(pm.name, 'ALL METHODS') AS payment_method,
       COUNT(*) AS transactions,
       SUM(t.amount) AS total_spent
  FROM transactions t
  JOIN payment_methods pm ON pm.method_id = t.method_id
  JOIN categories c       ON c.category_id = t.category_id
 WHERE t.user_id = 2 AND c.type = 'EXPENSE'
 GROUP BY pm.name WITH ROLLUP;

-- B4. Each user's largest one-off expense, ignoring auto-generated rent etc. (correlated subquery)
SELECT d.user_id, d.full_name, d.category, d.amount, d.txn_date, d.note
  FROM v_transaction_details d
 WHERE d.txn_type = 'EXPENSE' AND d.is_recurring = 0
   AND d.amount = (SELECT MAX(d2.amount)
                     FROM v_transaction_details d2
                    WHERE d2.user_id = d.user_id
                      AND d2.txn_type = 'EXPENSE' AND d2.is_recurring = 0);

-- B5. Riya's category spending vs previous month, % change (LAG)
SELECT user_id, category, month, total_spent, prev_month_spent,
       ROUND(100 * (total_spent - prev_month_spent) / prev_month_spent, 1) AS pct_change
  FROM (SELECT user_id, category, month, total_spent,
               LAG(total_spent) OVER (PARTITION BY user_id, category ORDER BY month) AS prev_month_spent
          FROM v_category_expense_report) x
 WHERE user_id = 2 AND prev_month_spent IS NOT NULL
 ORDER BY category, month;

-- B6. Fixed monthly commitments vs recurring income (recurring schedules normalised to one month)
SELECT r.user_id, u.full_name,
       ROUND(SUM(CASE WHEN c.type = 'INCOME'  THEN r.amount * f.per_month ELSE 0 END), 2) AS recurring_income,
       ROUND(SUM(CASE WHEN c.type = 'EXPENSE' THEN r.amount * f.per_month ELSE 0 END), 2) AS recurring_expenses
  FROM recurring_transactions r
  JOIN users u      ON u.user_id = r.user_id
  JOIN categories c ON c.category_id = r.category_id
  JOIN (SELECT 'DAILY' AS frequency, 30 AS per_month
        UNION ALL SELECT 'WEEKLY', 4.33
        UNION ALL SELECT 'MONTHLY', 1
        UNION ALL SELECT 'YEARLY', 1/12) f ON f.frequency = r.frequency
 WHERE r.is_active = 1
 GROUP BY r.user_id, u.full_name;

-- B7. Riya's spending pattern by weekday
SELECT DAYNAME(t.txn_date) AS weekday,
       COUNT(*) AS transactions,
       ROUND(AVG(t.amount), 2) AS avg_expense,
       SUM(t.amount) AS total_expense
  FROM transactions t
  JOIN categories c ON c.category_id = t.category_id
 WHERE t.user_id = 2 AND c.type = 'EXPENSE'
 GROUP BY DAYOFWEEK(t.txn_date), DAYNAME(t.txn_date)
 ORDER BY DAYOFWEEK(t.txn_date);

-- B8. Budget health per user and month (how many budgets are OK / WARNING / EXCEEDED)
SELECT user_id, month,
       COUNT(*) AS budgets_set,
       SUM(status = 'OK')       AS ok,
       SUM(status = 'WARNING')  AS warning,
       SUM(status = 'EXCEEDED') AS exceeded
  FROM v_budget_status
 GROUP BY user_id, month
 ORDER BY user_id, month;

-- B9. Users who have exceeded at least one budget (EXISTS)
SELECT u.user_id, u.full_name
  FROM users u
 WHERE EXISTS (SELECT 1 FROM v_budget_status v
                WHERE v.user_id = u.user_id AND v.status = 'EXCEEDED');

-- B10. Users who have never set a budget (NOT EXISTS)
SELECT u.user_id, u.full_name, u.role
  FROM users u
 WHERE NOT EXISTS (SELECT 1 FROM budgets b WHERE b.user_id = u.user_id);

-- B11. Categories Riya has spent in that Kabir never has (anti-join)
SELECT DISTINCT c.name
  FROM transactions t
  JOIN categories c ON c.category_id = t.category_id
 WHERE t.user_id = 2
   AND NOT EXISTS (SELECT 1 FROM transactions k
                    WHERE k.user_id = 3 AND k.category_id = t.category_id)
 ORDER BY c.name;

-- B12. Recurring entries and the transactions they generated
SELECT r.recurring_id, r.note, r.frequency, r.is_active, r.next_due_date,
       COUNT(t.txn_id) AS generated_transactions
  FROM recurring_transactions r
  LEFT JOIN transactions t ON t.recurring_id = r.recurring_id
 GROUP BY r.recurring_id, r.note, r.frequency, r.is_active, r.next_due_date;


/* =====================================================================
   C. STORED PROCEDURE DEMOS  (these change data)
   ===================================================================== */

-- C1. Full monthly report for Riya, November 2026 (4 result sets)
CALL sp_monthly_report(2, 2026, 11);

-- C2. Add a transaction through the procedure. Kabir's Entertainment budget is
--     already at WARNING, so this expense pushes it over the limit and the
--     trigger writes an EXCEEDED alert automatically.
SET @new_id = 0;
CALL sp_add_transaction(3, 9, 2, 900.00, '2026-11-29', 'Weekend movie and dinner', @new_id);
SELECT @new_id AS new_transaction_id;
SELECT alert_id, alert_type, message FROM v_user_alerts WHERE user_id = 3 ORDER BY alert_id DESC LIMIT 1;

-- C3. Generate all recurring transactions due up to 31 Dec 2026
SET @generated = 0;
CALL sp_process_recurring('2026-12-31', @generated);
SELECT @generated AS recurring_transactions_created;

-- C4. Copy Riya's November budgets to December
CALL sp_copy_budgets(2, '2026-11-01', '2026-12-01');
SELECT category, limit_amount, status FROM v_budget_status WHERE user_id = 2 AND month = '2026-12';


/* =====================================================================
   D. TRIGGER AND CONSTRAINT DEMOS  (these change data)
   ===================================================================== */

-- D1. Audit trail: edit one transaction, delete another, then read the log
UPDATE transactions SET amount = 450.00
 WHERE user_id = 3 AND txn_date = '2026-11-28' AND note = 'Cab';
DELETE FROM transactions WHERE txn_id = @new_id;
SELECT audit_id, txn_id, action, old_amount, new_amount, old_txn_date
  FROM transaction_audit ORDER BY audit_id;

/* D2. Rules the database enforces. Each statement below FAILS on purpose.
       Uncomment one at a time to show it in the viva.

   -- Budget on an INCOME category (trigger):
   INSERT INTO budgets (user_id, category_id, month_start, limit_amount)
   VALUES (2, 1, '2027-01-01', 5000);

   -- Negative amount (CHECK constraint):
   INSERT INTO transactions (user_id, category_id, method_id, amount, txn_date)
   VALUES (2, 6, 2, -50, '2026-11-29');

   -- Budget month not on the 1st (CHECK constraint):
   INSERT INTO budgets (user_id, category_id, month_start, limit_amount)
   VALUES (2, 6, '2027-01-15', 5000);

   -- Duplicate budget for same user + category + month (UNIQUE):
   INSERT INTO budgets (user_id, category_id, month_start, limit_amount)
   VALUES (2, 6, '2026-11-01', 9000);

   -- Delete a category that is in use (FOREIGN KEY ... RESTRICT):
   DELETE FROM categories WHERE category_id = 6;
*/
