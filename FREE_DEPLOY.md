# Free deployment (Render, no paid database)

The Dockerfile runs the website and its own MariaDB in one container, so you only need GitHub + Render.
Catch: the database is rebuilt from the seed script every time the container starts or wakes up,
so anything added while demoing is lost after a restart. That is fine for showing the project.

1. From THIS folder in PowerShell:
   git init
   git add .
   git commit -m "Personal finance tracker"
   git branch -M main
   git remote add origin https://github.com/YOUR_USERNAME/YOUR_REPO.git
   git push -u origin main
2. render.com > New > Web Service > pick the repo. Render detects the Dockerfile. Choose the Free instance type.
3. Add one environment variable: JWT_SECRET = a long random string.
4. Create Web Service. The first start takes a minute or two. Log in with riya@example.com / Riya@123.

Free services sleep when idle, so open the site a minute before your viva.
If the deploy fails or the service restarts in a loop, read the Logs tab (memory limits are the likely cause).
