require('dotenv').config();
const express = require('express'), mysql = require('mysql2/promise'), bcrypt = require('bcryptjs'),
  jwt = require('jsonwebtoken'), crypto = require('crypto'), cookieParser = require('cookie-parser'), path = require('path');
const SECRET = process.env.JWT_SECRET || 'dev-secret-change-me';
const pool = mysql.createPool({ host: process.env.DB_HOST || 'localhost', user: process.env.DB_USER || 'root',
  password: process.env.DB_PASSWORD || '', database: process.env.DB_NAME || 'personal_finance_db', dateStrings: true,
  port: Number(process.env.DB_PORT) || 3306,
  ssl: process.env.DB_SSL === 'true' ? (process.env.DB_CA ? { ca: process.env.DB_CA } : { rejectUnauthorized: false }) : undefined });
const app = express();
app.set('trust proxy', 1);
app.use(express.json(), cookieParser(), express.static(path.join(__dirname, 'public')));

const q = (sql, p = []) => pool.query(sql, p).then(([r]) => r);
const ym = v => (/^\d{4}-(0[1-9]|1[0-2])$/.test(v || '') ? v : null);
const wrap = fn => (req, res) => fn(req, res).catch(e => {
  const s = e.status || (e.sqlState === '45000' || [4025, 3819].includes(e.errno) || e.errno === 1048 || e.errno === 1452 ? 400
    : e.code === 'ER_DUP_ENTRY' || e.errno === 1451 ? 409 : 500);
  if (s === 500) console.error(e);
  res.status(s).json({ error: s === 500 ? 'Server error' : s === 409 ? 'Already exists or still in use' : e.sqlMessage || e.message });
});
const setCookie = (res, u) => res.cookie('token', jwt.sign({ id: u.user_id, role: u.role }, SECRET, { expiresIn: '7d' }),
  { httpOnly: true, sameSite: 'strict', secure: process.env.NODE_ENV === 'production', maxAge: 7 * 864e5 });
const auth = (req, res, next) => { try { req.user = jwt.verify(req.cookies.token, SECRET); next(); }
  catch { res.status(401).json({ error: 'Please log in' }); } };
const admin = (req, res, next) => (req.user.role === 'ADMIN' ? next() : res.status(403).json({ error: 'Admins only' }));
const A = (m, p, ...h) => app[m]('/api/' + p, ...h.slice(0, -1), wrap(h[h.length - 1]));

// ---- auth ----
A('post', 'register', async (req, res) => {
  const { full_name, email, password } = req.body;
  if (!full_name || !/^\S+@\S+\.\S+$/.test(email || '') || (password || '').length < 6)
    return res.status(400).json({ error: 'Name, valid email and a password of 6+ characters are required' });
  const r = await q('INSERT INTO users (full_name,email,password_hash) VALUES (?,?,?)',
    [full_name.trim(), email.trim().toLowerCase(), await bcrypt.hash(password, 10)]);
  setCookie(res, { user_id: r.insertId, role: 'USER' }); res.json({ ok: true });
});
A('post', 'login', async (req, res) => {
  const [u] = await q('SELECT * FROM users WHERE email=?', [(req.body.email || '').trim().toLowerCase()]);
  const pw = req.body.password || ''; let ok = false;
  if (u && /^[0-9a-f]{64}$/.test(u.password_hash)) {            // seeded SHA-256 hash: verify, then upgrade to bcrypt
    ok = crypto.createHash('sha256').update(pw).digest('hex') === u.password_hash;
    if (ok) await q('UPDATE users SET password_hash=? WHERE user_id=?', [await bcrypt.hash(pw, 10), u.user_id]);
  } else if (u) ok = await bcrypt.compare(pw, u.password_hash);
  if (!ok) return res.status(401).json({ error: 'Invalid email or password' });
  setCookie(res, u); res.json({ ok: true });
});
app.post('/api/logout', (req, res) => res.clearCookie('token').json({ ok: true }));
A('get', 'me', auth, async (req, res) => {
  const [u] = await q('SELECT user_id,full_name,email,role FROM users WHERE user_id=?', [req.user.id]);
  u ? res.json(u) : res.status(401).json({ error: 'Please log in' });
});
A('get', 'meta', auth, async (req, res) => res.json({
  categories: await q('SELECT * FROM categories ORDER BY type,name'), methods: await q('SELECT * FROM payment_methods ORDER BY name') }));

// ---- dashboard (views) ----
A('get', 'dashboard', auth, async (req, res) => {
  const id = req.user.id;
  const [{ m: latest }] = await q("SELECT DATE_FORMAT(MAX(txn_date),'%Y-%m') m FROM transactions WHERE user_id=?", [id]);
  const m = ym(req.query.month) || latest || new Date().toISOString().slice(0, 7);
  const [s] = await q('SELECT total_income,total_expense,net_savings,savings_rate_pct FROM v_monthly_summary WHERE user_id=? AND month=?', [id, m]);
  res.json({ month: m, summary: s || { total_income: 0, total_expense: 0, net_savings: 0, savings_rate_pct: null },
    categories: await q('SELECT category,total_spent,pct_of_month_expense FROM v_category_expense_report WHERE user_id=? AND month=? ORDER BY total_spent DESC', [id, m]),
    budgets: await q('SELECT * FROM v_budget_status WHERE user_id=? AND month=? ORDER BY used_pct DESC', [id, m]),
    alerts: await q('SELECT alert_id,alert_type,message,is_read FROM v_user_alerts WHERE user_id=? ORDER BY alert_id DESC LIMIT 10', [id]) });
});
A('post', 'alerts/read', auth, async (req, res) => {
  await q('UPDATE alerts a JOIN budgets b ON b.budget_id=a.budget_id SET a.is_read=1 WHERE b.user_id=?', [req.user.id]); res.json({ ok: true });
});

// ---- transactions (add goes through sp_add_transaction) ----
A('get', 'transactions', auth, async (req, res) => {
  const m = ym(req.query.month), p = [req.user.id]; let w = 't.user_id=?';
  if (m) { w += ' AND t.txn_date >= ? AND t.txn_date < DATE_ADD(?, INTERVAL 1 MONTH)'; p.push(m + '-01', m + '-01'); }
  res.json(await q(`SELECT t.txn_id,t.txn_date,t.amount,t.note,c.name category,c.type,pm.name method FROM transactions t
    JOIN categories c ON c.category_id=t.category_id JOIN payment_methods pm ON pm.method_id=t.method_id
    WHERE ${w} ORDER BY t.txn_date DESC,t.txn_id DESC LIMIT 300`, p));
});
A('post', 'transactions', auth, async (req, res) => {
  const b = req.body;
  await pool.query('CALL sp_add_transaction(?,?,?,?,?,?,@id)', [req.user.id, b.category_id, b.method_id, b.amount, b.txn_date || null, b.note || null]);
  res.json({ ok: true });
});
A('put', 'transactions/:id', auth, async (req, res) => {
  const b = req.body;
  const r = await q('UPDATE transactions SET category_id=?,method_id=?,amount=?,txn_date=?,note=? WHERE txn_id=? AND user_id=?',
    [b.category_id, b.method_id, b.amount, b.txn_date, b.note || null, req.params.id, req.user.id]);
  r.affectedRows ? res.json({ ok: true }) : res.status(404).json({ error: 'Not found' });
});
A('delete', 'transactions/:id', auth, async (req, res) => {
  await q('DELETE FROM transactions WHERE txn_id=? AND user_id=?', [req.params.id, req.user.id]); res.json({ ok: true });
});

// ---- budgets ----
A('get', 'budgets', auth, async (req, res) => res.json(await q('SELECT * FROM v_budget_status WHERE user_id=? AND month=? ORDER BY used_pct DESC', [req.user.id, ym(req.query.month)])));
A('post', 'budgets', auth, async (req, res) => {
  const b = req.body;
  await q('INSERT INTO budgets (user_id,category_id,month_start,limit_amount,alert_threshold_pct) VALUES (?,?,?,?,?)',
    [req.user.id, b.category_id, ym(b.month) + '-01', b.limit_amount, b.alert_threshold_pct || 80]); res.json({ ok: true });
});
A('post', 'budgets/copy', auth, async (req, res) => {
  await q('CALL sp_copy_budgets(?,?,?)', [req.user.id, ym(req.body.from) + '-01', ym(req.body.to) + '-01']); res.json({ ok: true });
});
A('delete', 'budgets/:id', auth, async (req, res) => {
  await q('DELETE FROM budgets WHERE budget_id=? AND user_id=?', [req.params.id, req.user.id]); res.json({ ok: true });
});

// ---- recurring ----
A('get', 'recurring', auth, async (req, res) => res.json(await q(`SELECT r.recurring_id,r.amount,r.frequency,r.next_due_date,r.is_active,r.note,c.name category
  FROM recurring_transactions r JOIN categories c ON c.category_id=r.category_id WHERE r.user_id=? ORDER BY r.next_due_date`, [req.user.id])));
A('post', 'recurring', auth, async (req, res) => {
  const b = req.body;
  await q('INSERT INTO recurring_transactions (user_id,category_id,method_id,amount,frequency,start_date,next_due_date,note) VALUES (?,?,?,?,?,?,?,?)',
    [req.user.id, b.category_id, b.method_id, b.amount, b.frequency, b.start_date, b.start_date, b.note || null]); res.json({ ok: true });
});
A('post', 'recurring/process', auth, async (req, res) => { await pool.query('CALL sp_process_recurring(CURDATE(), @n)'); res.json({ ok: true }); });
A('delete', 'recurring/:id', auth, async (req, res) => {
  await q('DELETE FROM recurring_transactions WHERE recurring_id=? AND user_id=?', [req.params.id, req.user.id]); res.json({ ok: true });
});

// ---- reports + admin ----
A('get', 'reports', auth, async (req, res) => res.json(await q('SELECT * FROM v_savings_analysis WHERE user_id=? ORDER BY month DESC', [req.user.id])));
A('get', 'admin/users', auth, admin, async (req, res) => res.json(await q('SELECT * FROM v_admin_user_activity')));
A('get', 'admin/audit', auth, admin, async (req, res) => res.json(await q('SELECT * FROM transaction_audit ORDER BY audit_id DESC LIMIT 50')));
A('post', 'admin/categories', auth, admin, async (req, res) => {
  await q('INSERT INTO categories (name,type) VALUES (?,?)', [req.body.name, req.body.type]); res.json({ ok: true });
});

app.listen(process.env.PORT || 3000, () => console.log('Running on http://localhost:' + (process.env.PORT || 3000)));
