/* =====================================================================
   PERSONAL FINANCE AND EXPENSE TRACKING SYSTEM
   DBMS Capstone Project  |  Target: MySQL 8.0+ (also runs on MariaDB 10.5+)

   Run this ONE file to build everything:
       mysql -u root -p < personal_finance_db.sql
   (or open it in MySQL Workbench and press the lightning-bolt button)

   Contents
     1. Database + tables (3NF, constraints, indexes)
     2. Functions
     3. Triggers (budget alerts, budget validation, audit trail)
     4. Stored procedures
     5. Views (reports)
     6. Sample data
     7. Optional role-based DB accounts (commented out)
   ===================================================================== */

DROP DATABASE IF EXISTS personal_finance_db;
CREATE DATABASE personal_finance_db
    CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE personal_finance_db;


/* =====================================================================
   1. TABLES
   ===================================================================== */

-- 1.1 Users (role-based: USER / ADMIN)
CREATE TABLE users (
    user_id        INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    full_name      VARCHAR(100)  NOT NULL,
    email          VARCHAR(150)  NOT NULL,
    password_hash  CHAR(64)      NOT NULL,            -- SHA-256 hex digest
    role           ENUM('USER','ADMIN') NOT NULL DEFAULT 'USER',
    created_at     TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_users PRIMARY KEY (user_id),
    CONSTRAINT uq_users_email UNIQUE (email),
    CONSTRAINT chk_users_email CHECK (email LIKE '%_@_%._%')
) ENGINE=InnoDB;

-- 1.2 Categories (each category is either INCOME or EXPENSE)
--     A transaction's type is derived from its category, so the type is
--     stored once here and never repeated in `transactions` (3NF).
CREATE TABLE categories (
    category_id    SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
    name           VARCHAR(60)   NOT NULL,
    type           ENUM('INCOME','EXPENSE') NOT NULL,
    CONSTRAINT pk_categories PRIMARY KEY (category_id),
    CONSTRAINT uq_categories_name_type UNIQUE (name, type)
) ENGINE=InnoDB;

-- 1.3 Payment methods (lookup table)
CREATE TABLE payment_methods (
    method_id      TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
    name           VARCHAR(40)   NOT NULL,
    CONSTRAINT pk_payment_methods PRIMARY KEY (method_id),
    CONSTRAINT uq_payment_methods_name UNIQUE (name)
) ENGINE=InnoDB;

-- 1.4 Recurring transactions (salary, rent, subscriptions ...)
CREATE TABLE recurring_transactions (
    recurring_id   INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    user_id        INT UNSIGNED  NOT NULL,
    category_id    SMALLINT UNSIGNED NOT NULL,
    method_id      TINYINT UNSIGNED  NOT NULL,
    amount         DECIMAL(12,2) NOT NULL,
    frequency      ENUM('DAILY','WEEKLY','MONTHLY','YEARLY') NOT NULL,
    start_date     DATE          NOT NULL,
    end_date       DATE          NULL,                -- NULL = runs forever
    next_due_date  DATE          NOT NULL,
    is_active      BOOLEAN       NOT NULL DEFAULT 1,
    note           VARCHAR(255)  NULL,
    CONSTRAINT pk_recurring PRIMARY KEY (recurring_id),
    CONSTRAINT fk_recurring_user     FOREIGN KEY (user_id)     REFERENCES users (user_id)              ON DELETE CASCADE,
    CONSTRAINT fk_recurring_category FOREIGN KEY (category_id) REFERENCES categories (category_id)     ON DELETE RESTRICT,
    CONSTRAINT fk_recurring_method   FOREIGN KEY (method_id)   REFERENCES payment_methods (method_id)  ON DELETE RESTRICT,
    CONSTRAINT chk_recurring_amount  CHECK (amount > 0),
    CONSTRAINT chk_recurring_dates   CHECK (end_date IS NULL OR end_date >= start_date),
    INDEX idx_recurring_due (is_active, next_due_date)
) ENGINE=InnoDB;

-- 1.5 Transactions (every income / expense entry)
CREATE TABLE transactions (
    txn_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    user_id        INT UNSIGNED  NOT NULL,
    category_id    SMALLINT UNSIGNED NOT NULL,
    method_id      TINYINT UNSIGNED  NOT NULL,
    recurring_id   INT UNSIGNED  NULL,                -- set when auto-generated
    amount         DECIMAL(12,2) NOT NULL,
    txn_date       DATE          NOT NULL,
    note           VARCHAR(255)  NULL,
    created_at     TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_transactions PRIMARY KEY (txn_id),
    CONSTRAINT fk_txn_user      FOREIGN KEY (user_id)      REFERENCES users (user_id)                  ON DELETE CASCADE,
    CONSTRAINT fk_txn_category  FOREIGN KEY (category_id)  REFERENCES categories (category_id)         ON DELETE RESTRICT,
    CONSTRAINT fk_txn_method    FOREIGN KEY (method_id)    REFERENCES payment_methods (method_id)      ON DELETE RESTRICT,
    CONSTRAINT fk_txn_recurring FOREIGN KEY (recurring_id) REFERENCES recurring_transactions (recurring_id) ON DELETE SET NULL,
    CONSTRAINT chk_txn_amount   CHECK (amount > 0),
    INDEX idx_txn_user_date     (user_id, txn_date),
    INDEX idx_txn_user_cat_date (user_id, category_id, txn_date)
) ENGINE=InnoDB;

-- 1.6 Budgets (one limit per user + EXPENSE category + month)
CREATE TABLE budgets (
    budget_id            INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    user_id              INT UNSIGNED  NOT NULL,
    category_id          SMALLINT UNSIGNED NOT NULL,
    month_start          DATE          NOT NULL,      -- always the 1st of the month
    limit_amount         DECIMAL(12,2) NOT NULL,
    alert_threshold_pct  TINYINT UNSIGNED NOT NULL DEFAULT 80,
    CONSTRAINT pk_budgets PRIMARY KEY (budget_id),
    CONSTRAINT uq_budget_user_cat_month UNIQUE (user_id, category_id, month_start),
    CONSTRAINT fk_budget_user     FOREIGN KEY (user_id)     REFERENCES users (user_id)          ON DELETE CASCADE,
    CONSTRAINT fk_budget_category FOREIGN KEY (category_id) REFERENCES categories (category_id) ON DELETE RESTRICT,
    CONSTRAINT chk_budget_limit     CHECK (limit_amount > 0),
    CONSTRAINT chk_budget_threshold CHECK (alert_threshold_pct BETWEEN 1 AND 100),
    CONSTRAINT chk_budget_month     CHECK (DAY(month_start) = 1)
) ENGINE=InnoDB;

-- 1.7 Alerts (written automatically by a trigger; user is reachable via budget)
CREATE TABLE alerts (
    alert_id       INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    budget_id      INT UNSIGNED  NOT NULL,
    alert_type     ENUM('WARNING','EXCEEDED') NOT NULL,
    spent_amount   DECIMAL(14,2) NOT NULL,
    message        VARCHAR(255)  NOT NULL,
    is_read        BOOLEAN       NOT NULL DEFAULT 0,
    created_at     TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_alerts PRIMARY KEY (alert_id),
    CONSTRAINT fk_alert_budget FOREIGN KEY (budget_id) REFERENCES budgets (budget_id) ON DELETE CASCADE,
    INDEX idx_alert_budget_read (budget_id, is_read)
) ENGINE=InnoDB;

-- 1.8 Audit trail (no foreign keys on purpose: rows must outlive deleted data)
CREATE TABLE transaction_audit (
    audit_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    txn_id           BIGINT UNSIGNED NOT NULL,
    user_id          INT UNSIGNED    NOT NULL,
    action           ENUM('UPDATE','DELETE') NOT NULL,
    old_amount       DECIMAL(12,2)   NULL,
    new_amount       DECIMAL(12,2)   NULL,
    old_category_id  SMALLINT UNSIGNED NULL,
    new_category_id  SMALLINT UNSIGNED NULL,
    old_txn_date     DATE            NULL,
    new_txn_date     DATE            NULL,
    changed_at       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_audit PRIMARY KEY (audit_id),
    INDEX idx_audit_txn (txn_id)
) ENGINE=InnoDB;


/* =====================================================================
   2. FUNCTIONS
   ===================================================================== */
DELIMITER $$

-- Total spent by a user in one category during the month starting p_month_start
CREATE FUNCTION fn_month_spent(p_user_id INT UNSIGNED,
                               p_category_id SMALLINT UNSIGNED,
                               p_month_start DATE)
RETURNS DECIMAL(14,2)
READS SQL DATA
BEGIN
    RETURN (SELECT COALESCE(SUM(t.amount), 0)
              FROM transactions t
             WHERE t.user_id     = p_user_id
               AND t.category_id = p_category_id
               AND t.txn_date   >= p_month_start
               AND t.txn_date    < DATE_ADD(p_month_start, INTERVAL 1 MONTH));
END$$

-- Budget status level: 0 = OK, 1 = WARNING (>= threshold %), 2 = EXCEEDED (> limit)
CREATE FUNCTION fn_budget_level(p_spent DECIMAL(14,2),
                                p_limit DECIMAL(12,2),
                                p_threshold_pct TINYINT UNSIGNED)
RETURNS TINYINT
DETERMINISTIC
BEGIN
    RETURN CASE
             WHEN p_spent > p_limit                          THEN 2
             WHEN p_spent >= p_limit * p_threshold_pct / 100 THEN 1
             ELSE 0
           END;
END$$


/* =====================================================================
   3. TRIGGERS
   ===================================================================== */

-- 3.1 Budgets may only be set on EXPENSE categories
CREATE TRIGGER trg_budget_bi
BEFORE INSERT ON budgets
FOR EACH ROW
BEGIN
    IF (SELECT type FROM categories WHERE category_id = NEW.category_id) <> 'EXPENSE' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Budgets can only be set on EXPENSE categories';
    END IF;
END$$

CREATE TRIGGER trg_budget_bu
BEFORE UPDATE ON budgets
FOR EACH ROW
BEGIN
    IF (SELECT type FROM categories WHERE category_id = NEW.category_id) <> 'EXPENSE' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Budgets can only be set on EXPENSE categories';
    END IF;
END$$

-- 3.2 OVERSPENDING ALERTS: after every new expense, compare the month's spend
--     to the budget. An alert is raised only when the status gets WORSE
--     (OK -> WARNING, WARNING -> EXCEEDED, OK -> EXCEEDED) so users are not spammed.
CREATE TRIGGER trg_txn_ai_budget_alert
AFTER INSERT ON transactions
FOR EACH ROW
BEGIN
    DECLARE v_type        VARCHAR(10);
    DECLARE v_cat_name    VARCHAR(60);
    DECLARE v_budget_id   INT UNSIGNED DEFAULT NULL;
    DECLARE v_limit       DECIMAL(12,2);
    DECLARE v_pct         TINYINT UNSIGNED;
    DECLARE v_month_start DATE;
    DECLARE v_spent       DECIMAL(14,2);
    DECLARE v_old_level   TINYINT;
    DECLARE v_new_level   TINYINT;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_budget_id = NULL;

    SELECT type, name INTO v_type, v_cat_name
      FROM categories WHERE category_id = NEW.category_id;

    IF v_type = 'EXPENSE' THEN
        SET v_month_start = DATE_SUB(NEW.txn_date, INTERVAL DAYOFMONTH(NEW.txn_date) - 1 DAY);

        SELECT budget_id, limit_amount, alert_threshold_pct
          INTO v_budget_id, v_limit, v_pct
          FROM budgets
         WHERE user_id = NEW.user_id
           AND category_id = NEW.category_id
           AND month_start = v_month_start;

        IF v_budget_id IS NOT NULL THEN
            SET v_spent     = fn_month_spent(NEW.user_id, NEW.category_id, v_month_start);
            SET v_new_level = fn_budget_level(v_spent, v_limit, v_pct);
            SET v_old_level = fn_budget_level(v_spent - NEW.amount, v_limit, v_pct);

            IF v_new_level > v_old_level THEN
                INSERT INTO alerts (budget_id, alert_type, spent_amount, message)
                VALUES (v_budget_id,
                        IF(v_new_level = 2, 'EXCEEDED', 'WARNING'),
                        v_spent,
                        CONCAT(IF(v_new_level = 2, 'Budget exceeded for ', 'Nearing budget limit for '),
                               v_cat_name, ' (', DATE_FORMAT(v_month_start, '%b %Y'), '): spent ',
                               v_spent, ' of ', v_limit));
            END IF;
        END IF;
    END IF;
END$$

-- 3.3 AUDIT TRAIL: log edits and deletions of transactions
CREATE TRIGGER trg_txn_au_audit
AFTER UPDATE ON transactions
FOR EACH ROW
BEGIN
    IF OLD.amount <> NEW.amount
       OR OLD.category_id <> NEW.category_id
       OR OLD.txn_date <> NEW.txn_date THEN
        INSERT INTO transaction_audit
            (txn_id, user_id, action, old_amount, new_amount,
             old_category_id, new_category_id, old_txn_date, new_txn_date)
        VALUES
            (OLD.txn_id, OLD.user_id, 'UPDATE', OLD.amount, NEW.amount,
             OLD.category_id, NEW.category_id, OLD.txn_date, NEW.txn_date);
    END IF;
END$$

CREATE TRIGGER trg_txn_ad_audit
AFTER DELETE ON transactions
FOR EACH ROW
BEGIN
    INSERT INTO transaction_audit
        (txn_id, user_id, action, old_amount, old_category_id, old_txn_date)
    VALUES
        (OLD.txn_id, OLD.user_id, 'DELETE', OLD.amount, OLD.category_id, OLD.txn_date);
END$$


/* =====================================================================
   4. STORED PROCEDURES
   ===================================================================== */

-- 4.1 Add a transaction (validates the amount, defaults the date, returns the new id)
CREATE PROCEDURE sp_add_transaction(
    IN  p_user_id     INT UNSIGNED,
    IN  p_category_id SMALLINT UNSIGNED,
    IN  p_method_id   TINYINT UNSIGNED,
    IN  p_amount      DECIMAL(12,2),
    IN  p_txn_date    DATE,
    IN  p_note        VARCHAR(255),
    OUT p_txn_id      BIGINT UNSIGNED)
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Amount must be greater than zero';
    END IF;

    INSERT INTO transactions (user_id, category_id, method_id, amount, txn_date, note)
    VALUES (p_user_id, p_category_id, p_method_id, p_amount,
            COALESCE(p_txn_date, CURRENT_DATE), p_note);

    SET p_txn_id = LAST_INSERT_ID();
END$$

-- 4.2 Generate every recurring transaction that is due up to p_as_of.
--     Catches up on missed periods, then moves next_due_date forward and
--     switches off schedules that have passed their end_date.
CREATE PROCEDURE sp_process_recurring(IN p_as_of DATE, OUT p_generated INT)
BEGIN
    DECLARE v_rows INT DEFAULT 0;
    SET p_generated = 0;

    gen_loop: LOOP
        INSERT INTO transactions
            (user_id, category_id, method_id, recurring_id, amount, txn_date, note)
        SELECT r.user_id, r.category_id, r.method_id, r.recurring_id, r.amount,
               r.next_due_date, CONCAT('Auto: ', COALESCE(r.note, 'recurring transaction'))
          FROM recurring_transactions r
         WHERE r.is_active = 1
           AND r.next_due_date <= p_as_of
           AND (r.end_date IS NULL OR r.next_due_date <= r.end_date);

        SET v_rows = ROW_COUNT();
        IF v_rows = 0 THEN
            LEAVE gen_loop;
        END IF;
        SET p_generated = p_generated + v_rows;

        UPDATE recurring_transactions r
           SET r.next_due_date = CASE r.frequency
                                   WHEN 'DAILY'   THEN DATE_ADD(r.next_due_date, INTERVAL 1 DAY)
                                   WHEN 'WEEKLY'  THEN DATE_ADD(r.next_due_date, INTERVAL 1 WEEK)
                                   WHEN 'MONTHLY' THEN DATE_ADD(r.next_due_date, INTERVAL 1 MONTH)
                                   ELSE                DATE_ADD(r.next_due_date, INTERVAL 1 YEAR)
                                 END
         WHERE r.is_active = 1
           AND r.next_due_date <= p_as_of
           AND (r.end_date IS NULL OR r.next_due_date <= r.end_date);

        UPDATE recurring_transactions
           SET is_active = 0
         WHERE is_active = 1
           AND end_date IS NOT NULL
           AND next_due_date > end_date;
    END LOOP;
END$$

-- 4.3 Copy one month's budgets to another month (skips budgets that already exist).
--     Pass any date inside each month.
CREATE PROCEDURE sp_copy_budgets(IN p_user_id INT UNSIGNED, IN p_from_month DATE, IN p_to_month DATE)
BEGIN
    DECLARE v_from DATE;
    DECLARE v_to   DATE;
    SET v_from = DATE_SUB(p_from_month, INTERVAL DAYOFMONTH(p_from_month) - 1 DAY);
    SET v_to   = DATE_SUB(p_to_month,   INTERVAL DAYOFMONTH(p_to_month)   - 1 DAY);

    INSERT INTO budgets (user_id, category_id, month_start, limit_amount, alert_threshold_pct)
    SELECT b.user_id, b.category_id, v_to, b.limit_amount, b.alert_threshold_pct
      FROM budgets b
     WHERE b.user_id = p_user_id
       AND b.month_start = v_from
       AND NOT EXISTS (SELECT 1 FROM budgets x
                        WHERE x.user_id = b.user_id
                          AND x.category_id = b.category_id
                          AND x.month_start = v_to);
END$$

-- 4.4 Full monthly financial report for one user (returns 4 result sets)
CREATE PROCEDURE sp_monthly_report(IN p_user_id INT UNSIGNED, IN p_year SMALLINT, IN p_month TINYINT)
BEGIN
    DECLARE v_start DATE;
    SET v_start = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');

    -- (1) Income / expense / savings summary
    SELECT DATE_FORMAT(v_start, '%M %Y') AS report_month,
           COALESCE(SUM(CASE WHEN c.type = 'INCOME'  THEN t.amount END), 0) AS total_income,
           COALESCE(SUM(CASE WHEN c.type = 'EXPENSE' THEN t.amount END), 0) AS total_expense,
           COALESCE(SUM(CASE WHEN c.type = 'INCOME' THEN t.amount ELSE -t.amount END), 0) AS net_savings
      FROM transactions t
      JOIN categories c ON c.category_id = t.category_id
     WHERE t.user_id = p_user_id
       AND t.txn_date >= v_start
       AND t.txn_date <  DATE_ADD(v_start, INTERVAL 1 MONTH);

    -- (2) Category-wise expenses with share of the month's total
    SELECT c.name AS category,
           COUNT(*) AS txn_count,
           SUM(t.amount) AS total_spent,
           ROUND(100 * SUM(t.amount) / SUM(SUM(t.amount)) OVER (), 2) AS pct_of_expenses
      FROM transactions t
      JOIN categories c ON c.category_id = t.category_id
     WHERE t.user_id = p_user_id
       AND c.type = 'EXPENSE'
       AND t.txn_date >= v_start
       AND t.txn_date <  DATE_ADD(v_start, INTERVAL 1 MONTH)
     GROUP BY c.category_id, c.name
     ORDER BY total_spent DESC;

    -- (3) Budget vs actual
    SELECT category, limit_amount, spent, remaining, used_pct, status
      FROM v_budget_status
     WHERE user_id = p_user_id
       AND month = DATE_FORMAT(v_start, '%Y-%m')
     ORDER BY used_pct DESC;

    -- (4) Alerts raised for that month's budgets
    SELECT alert_type, message, is_read
      FROM v_user_alerts
     WHERE user_id = p_user_id
       AND month = DATE_FORMAT(v_start, '%Y-%m')
     ORDER BY alert_id;
END$$

DELIMITER ;


/* =====================================================================
   5. VIEWS (reports)
   ===================================================================== */

-- 5.1 Every transaction with readable names
CREATE VIEW v_transaction_details AS
SELECT t.txn_id, t.user_id, u.full_name, t.txn_date,
       c.name AS category, c.type AS txn_type,
       pm.name AS payment_method, t.amount, t.note,
       (t.recurring_id IS NOT NULL) AS is_recurring
  FROM transactions t
  JOIN users u            ON u.user_id = t.user_id
  JOIN categories c       ON c.category_id = t.category_id
  JOIN payment_methods pm ON pm.method_id = t.method_id;

-- 5.2 MONTHLY FINANCIAL SUMMARY
CREATE VIEW v_monthly_summary AS
SELECT m.user_id, m.month, m.total_income, m.total_expense, m.net_savings,
       ROUND(100 * m.net_savings / NULLIF(m.total_income, 0), 2) AS savings_rate_pct
  FROM (SELECT t.user_id,
               DATE_FORMAT(t.txn_date, '%Y-%m') AS month,
               SUM(CASE WHEN c.type = 'INCOME'  THEN t.amount ELSE 0 END) AS total_income,
               SUM(CASE WHEN c.type = 'EXPENSE' THEN t.amount ELSE 0 END) AS total_expense,
               SUM(CASE WHEN c.type = 'INCOME'  THEN t.amount ELSE -t.amount END) AS net_savings
          FROM transactions t
          JOIN categories c ON c.category_id = t.category_id
         GROUP BY t.user_id, DATE_FORMAT(t.txn_date, '%Y-%m')) m;

-- 5.3 CATEGORY-WISE EXPENSE REPORT (with % share of the month)
CREATE VIEW v_category_expense_report AS
SELECT t.user_id,
       DATE_FORMAT(t.txn_date, '%Y-%m') AS month,
       c.name AS category,
       COUNT(*) AS txn_count,
       SUM(t.amount) AS total_spent,
       ROUND(100 * SUM(t.amount) /
             SUM(SUM(t.amount)) OVER (PARTITION BY t.user_id, DATE_FORMAT(t.txn_date, '%Y-%m')), 2)
             AS pct_of_month_expense
  FROM transactions t
  JOIN categories c ON c.category_id = t.category_id
 WHERE c.type = 'EXPENSE'
 GROUP BY t.user_id, DATE_FORMAT(t.txn_date, '%Y-%m'), c.category_id, c.name;

-- 5.4 BUDGET vs ACTUAL
CREATE VIEW v_budget_status AS
SELECT x.budget_id, x.user_id,
       DATE_FORMAT(x.month_start, '%Y-%m') AS month,
       x.category, x.limit_amount, x.spent,
       x.limit_amount - x.spent AS remaining,
       ROUND(100 * x.spent / x.limit_amount, 1) AS used_pct,
       CASE fn_budget_level(x.spent, x.limit_amount, x.alert_threshold_pct)
            WHEN 2 THEN 'EXCEEDED' WHEN 1 THEN 'WARNING' ELSE 'OK' END AS status
  FROM (SELECT b.budget_id, b.user_id, b.month_start, c.name AS category,
               b.limit_amount, b.alert_threshold_pct,
               fn_month_spent(b.user_id, b.category_id, b.month_start) AS spent
          FROM budgets b
          JOIN categories c ON c.category_id = b.category_id) x;

-- 5.5 SAVINGS ANALYSIS (savings rate, running total, change vs previous month)
CREATE VIEW v_savings_analysis AS
SELECT s.user_id, s.month, s.total_income, s.total_expense, s.net_savings, s.savings_rate_pct,
       SUM(s.net_savings) OVER (PARTITION BY s.user_id ORDER BY s.month) AS cumulative_savings,
       s.net_savings - LAG(s.net_savings) OVER (PARTITION BY s.user_id ORDER BY s.month)
            AS change_vs_prev_month
  FROM v_monthly_summary s;

-- 5.6 Alerts with user + month, for the "notifications" screen
CREATE VIEW v_user_alerts AS
SELECT a.alert_id, b.user_id, DATE_FORMAT(b.month_start, '%Y-%m') AS month,
       a.alert_type, a.message, a.spent_amount, a.is_read, a.created_at
  FROM alerts a
  JOIN budgets b ON b.budget_id = a.budget_id;

-- 5.7 ADMIN overview of all users
CREATE VIEW v_admin_user_activity AS
SELECT u.user_id, u.full_name, u.email, u.role,
       COUNT(t.txn_id) AS total_transactions,
       COALESCE(SUM(CASE WHEN c.type = 'INCOME'  THEN t.amount END), 0) AS total_income,
       COALESCE(SUM(CASE WHEN c.type = 'EXPENSE' THEN t.amount END), 0) AS total_expense,
       MAX(t.txn_date) AS last_activity
  FROM users u
  LEFT JOIN transactions t ON t.user_id = u.user_id
  LEFT JOIN categories c   ON c.category_id = t.category_id
 GROUP BY u.user_id, u.full_name, u.email, u.role;


/* =====================================================================
   6. SAMPLE DATA
      Order matters: budgets are created BEFORE transactions so the
      overspending trigger fires while the data loads.
      Demo passwords: Admin@123, Riya@123, Kabir@123
   ===================================================================== */

INSERT INTO users (user_id, full_name, email, password_hash, role) VALUES
 (1, 'Aarav Admin',  'admin@financetracker.com', SHA2('Admin@123', 256), 'ADMIN'),
 (2, 'Riya Sharma',  'riya@example.com',         SHA2('Riya@123', 256),  'USER'),
 (3, 'Kabir Mehta',  'kabir@example.com',        SHA2('Kabir@123', 256), 'USER');

INSERT INTO categories (category_id, name, type) VALUES
 (1,  'Salary',            'INCOME'),
 (2,  'Freelance',         'INCOME'),
 (3,  'Interest',          'INCOME'),
 (4,  'Gift',              'INCOME'),
 (5,  'Rent',              'EXPENSE'),
 (6,  'Food & Groceries',  'EXPENSE'),
 (7,  'Transport',         'EXPENSE'),
 (8,  'Utilities',         'EXPENSE'),
 (9,  'Entertainment',     'EXPENSE'),
 (10, 'Shopping',          'EXPENSE'),
 (11, 'Health',            'EXPENSE'),
 (12, 'Education',         'EXPENSE'),
 (13, 'Travel',            'EXPENSE'),
 (14, 'Subscriptions',     'EXPENSE');

INSERT INTO payment_methods (method_id, name) VALUES
 (1, 'Cash'), (2, 'UPI'), (3, 'Debit Card'), (4, 'Credit Card'), (5, 'Net Banking');

-- Budgets: Riya sets September, then copies it forward with the procedure
INSERT INTO budgets (user_id, category_id, month_start, limit_amount, alert_threshold_pct) VALUES
 (2, 6,  '2026-09-01', 8000, 80),
 (2, 7,  '2026-09-01', 3000, 80),
 (2, 9,  '2026-09-01', 2500, 80),
 (2, 10, '2026-09-01', 5000, 80),
 (2, 14, '2026-09-01', 1000, 80);
CALL sp_copy_budgets(2, '2026-09-01', '2026-10-01');
CALL sp_copy_budgets(2, '2026-09-01', '2026-11-01');

-- Budgets: Kabir (October + November)
INSERT INTO budgets (user_id, category_id, month_start, limit_amount, alert_threshold_pct) VALUES
 (3, 6, '2026-10-01', 6000, 80), (3, 7, '2026-10-01', 2000, 80), (3, 9, '2026-10-01', 2000, 80),
 (3, 6, '2026-11-01', 6000, 80), (3, 7, '2026-11-01', 2000, 80), (3, 9, '2026-11-01', 2000, 80);

-- Recurring schedules (next_due_date starts equal to start_date)
INSERT INTO recurring_transactions
    (user_id, category_id, method_id, amount, frequency, start_date, end_date, next_due_date, note) VALUES
 (2, 1,  5, 65000, 'MONTHLY', '2026-09-01', NULL,         '2026-09-01', 'Monthly salary'),
 (2, 5,  2, 18000, 'MONTHLY', '2026-09-05', NULL,         '2026-09-05', 'House rent'),
 (2, 14, 4,   649, 'MONTHLY', '2026-09-10', NULL,         '2026-09-10', 'Streaming subscription'),
 (2, 12, 3,  3000, 'MONTHLY', '2026-09-15', '2026-10-31', '2026-09-15', 'Coaching fee (ends Oct)'),
 (3, 1,  5, 48000, 'MONTHLY', '2026-10-01', NULL,         '2026-10-01', 'Monthly salary'),
 (3, 5,  2, 12000, 'MONTHLY', '2026-10-03', NULL,         '2026-10-03', 'Room rent');

-- Generate all recurring entries due up to 29 Nov 2026
CALL sp_process_recurring('2026-11-29', @generated);

-- One-off transactions: Riya
INSERT INTO transactions (user_id, category_id, method_id, amount, txn_date, note) VALUES
 -- September
 (2, 6,  2, 1450.00, '2026-09-02', 'Weekly groceries'),
 (2, 7,  2,  320.00, '2026-09-04', 'Metro card recharge'),
 (2, 6,  2,  780.00, '2026-09-07', 'Dinner with friends'),
 (2, 10, 4, 2899.00, '2026-09-12', 'Headphones'),
 (2, 9,  2,  600.00, '2026-09-14', 'Movie night'),
 (2, 6,  2, 1620.00, '2026-09-18', 'Groceries'),
 (2, 8,  5, 1850.00, '2026-09-21', 'Electricity bill'),
 (2, 2,  5,12000.00, '2026-09-25', 'Logo design project'),
 (2, 11, 1,  950.00, '2026-09-27', 'Pharmacy'),
 (2, 7,  2,  450.00, '2026-09-29', 'Cab rides'),
 -- October
 (2, 6,  2, 1380.00, '2026-10-02', 'Groceries'),
 (2, 7,  2,  600.00, '2026-10-06', 'Auto and cab'),
 (2, 9,  4, 1200.00, '2026-10-08', 'Concert tickets'),
 (2, 6,  2, 2150.00, '2026-10-11', 'Birthday dinner'),
 (2, 10, 4, 4200.00, '2026-10-13', 'Festive clothing'),
 (2, 8,  5, 1920.00, '2026-10-15', 'Electricity bill'),
 (2, 6,  2, 1750.00, '2026-10-17', 'Groceries'),
 (2, 9,  2, 1400.00, '2026-10-19', 'Gaming and OTT rentals'),
 (2, 4,  2, 2000.00, '2026-10-22', 'Diwali gift from uncle'),
 (2, 10, 4, 1350.00, '2026-10-24', 'Books and accessories'),
 (2, 7,  2, 1100.00, '2026-10-26', 'Weekend trip cabs'),
 (2, 6,  2, 1500.00, '2026-10-28', 'Groceries'),
 (2, 3,  5,  340.00, '2026-10-30', 'Savings account interest'),
 -- November
 (2, 6,  2, 1600.00, '2026-11-02', 'Groceries'),
 (2, 7,  2,  900.00, '2026-11-04', 'Metro and cab'),
 (2, 12, 2, 2500.00, '2026-11-06', 'Online course'),
 (2, 9,  2,  800.00, '2026-11-08', 'Movie'),
 (2, 6,  2, 2300.00, '2026-11-09', 'Family dinner'),
 (2, 2,  5,18000.00, '2026-11-12', 'Website project'),
 (2, 8,  5, 2010.00, '2026-11-14', 'Electricity bill'),
 (2, 6,  2, 1900.00, '2026-11-16', 'Groceries'),
 (2, 10, 4, 6500.00, '2026-11-18', 'Early Black Friday sale'),
 (2, 11, 3, 1800.00, '2026-11-20', 'Dental check-up'),
 (2, 7,  2, 1250.00, '2026-11-22', 'Cabs'),
 (2, 6,  2, 2100.00, '2026-11-24', 'Groceries'),
 (2, 13, 4, 4800.00, '2026-11-26', 'Weekend trip to Jaipur'),
 (2, 9,  2, 1500.00, '2026-11-27', 'Concert');

-- One-off transactions: Kabir
INSERT INTO transactions (user_id, category_id, method_id, amount, txn_date, note) VALUES
 (3, 6,  2, 2200.00, '2026-10-04', 'Groceries'),
 (3, 7,  3, 1400.00, '2026-10-09', 'Bus pass and cabs'),
 (3, 9,  2, 1100.00, '2026-10-12', 'Movie and snacks'),
 (3, 6,  1, 2600.00, '2026-10-16', 'Mess and groceries'),
 (3, 8,  5, 1400.00, '2026-10-20', 'Electricity and internet'),
 (3, 6,  2, 2300.00, '2026-10-25', 'Groceries'),
 (3, 10, 4, 2400.00, '2026-10-29', 'Shoes'),
 (3, 6,  2, 2100.00, '2026-11-05', 'Groceries'),
 (3, 7,  3, 1700.00, '2026-11-08', 'Bus pass and cabs'),
 (3, 9,  2, 1600.00, '2026-11-11', 'Gaming subscription and movie'),
 (3, 2,  2, 7500.00, '2026-11-15', 'Tutoring payments'),
 (3, 6,  2, 1900.00, '2026-11-19', 'Groceries'),
 (3, 8,  5, 1350.00, '2026-11-23', 'Electricity and internet'),
 (3, 11, 4, 2200.00, '2026-11-25', 'Eye test and glasses'),
 (3, 7,  2,  400.00, '2026-11-28', 'Cab');


/* =====================================================================
   7. OPTIONAL: DATABASE-LEVEL ROLES (uncomment to demonstrate in viva)
      pf_admin  -> full control of the schema
      pf_user   -> can read reports (views) and call procedures only
   ===================================================================== */
-- CREATE USER 'pf_admin'@'localhost' IDENTIFIED BY 'ChangeMe#1';
-- GRANT ALL PRIVILEGES ON personal_finance_db.* TO 'pf_admin'@'localhost';
-- CREATE USER 'pf_user'@'localhost' IDENTIFIED BY 'ChangeMe#2';
-- GRANT SELECT ON personal_finance_db.v_transaction_details    TO 'pf_user'@'localhost';
-- GRANT SELECT ON personal_finance_db.v_monthly_summary        TO 'pf_user'@'localhost';
-- GRANT SELECT ON personal_finance_db.v_category_expense_report TO 'pf_user'@'localhost';
-- GRANT SELECT ON personal_finance_db.v_budget_status          TO 'pf_user'@'localhost';
-- GRANT SELECT ON personal_finance_db.v_savings_analysis       TO 'pf_user'@'localhost';
-- GRANT SELECT ON personal_finance_db.v_user_alerts            TO 'pf_user'@'localhost';
-- GRANT EXECUTE ON PROCEDURE personal_finance_db.sp_add_transaction TO 'pf_user'@'localhost';
-- GRANT EXECUTE ON PROCEDURE personal_finance_db.sp_monthly_report  TO 'pf_user'@'localhost';
-- FLUSH PRIVILEGES;
