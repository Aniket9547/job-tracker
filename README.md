# Job Tracker

A small Windows dashboard that collects new job ads, filters them by fixed rules, scores each one against my skills, and tracks applications and follow-ups.

I built it for my own search for entry-level data jobs.

![Job Tracker dashboard with made-up jobs](docs/screenshot.jpg)

All jobs in the demo, the screenshot and `sample_jobs.csv` are made up.

## What it does

- **Collects** new ads from several job sites with one click, through [Apify](https://apify.com) actors.
- **Filters** out senior roles, sales and voice roles, ads that ask for more than 1 year of experience, and duplicates.
- **Scores** each job out of 100 from skills, experience, location and freshness.
- **Tracks** status and follow-up dates, with undo.
- **Searches your own keywords**, which you add and remove in the dashboard.

## Try the demo

Open `index.html` in a browser. It uses made-up data and needs no setup.

## Run it with real data

You need Windows with PowerShell 5.1 and an Apify account.

1. On this page, click **Code > Download ZIP**. Right-click the ZIP and choose **Extract All**.
2. Open the extracted folder and double-click `Open Job Tracker.cmd`. Windows may show a warning because the file came from the internet. The code is all here to read first.
3. The dashboard opens at `http://localhost:8790/` with sample jobs.
4. Create a free account at [apify.com](https://apify.com) and copy your API token from **Settings > API & Integrations**.
5. In the dashboard, click **Apify token**, paste the token and save.
6. Add your own keywords, then click **Check for new jobs**.

Use your own token and never share it.

### Make it yours

The searches are set up for entry-level data jobs in Kolkata and remote India. To change that, edit `check_jobs.ps1`:

- **City:** replace `Kolkata` in the searches near the top, and in the `$place` line that scores the location.
- **Skills:** change the `$skills` list.
- **Kinds of job:** change `$wanted` and `$badTitle`.
- **Experience:** change the `1` in `if ($min -gt 1)`.

Each check uses Apify credit. The spending limit for each search is set in `check_jobs.ps1`.

To start with your own list, delete the sample rows from `job_tracker.csv` but keep at least one job and the header row.

## How it works

| File | Job |
|---|---|
| `job_server.ps1` | Local web server. Only this computer can reach it. |
| `check_jobs.ps1` | Runs the searches at the same time, then filters, scores and saves |
| `build_dashboard.ps1` | Builds the page from the CSV and the template |
| `dashboard_template.txt` | HTML, CSS and JavaScript, with no libraries |
| `autostart.ps1` | Optional: starts the program when you sign in to Windows |
| `index.html` | The demo page |

The data lives in one CSV file. The Apify token is encrypted with Windows DPAPI, so only the same Windows user on the same computer can read it.

## Limits

- The filter uses rules, not AI. It makes mistakes, so read each ad before you apply.
- The score is an estimate.
- It never applies to jobs for you.
- Check the terms of each job site before you collect data from it.

## Credits

Built with Claude as an AI coding partner. I defined the problem, the requirements and the filter rules, and tested it on my own job search.
