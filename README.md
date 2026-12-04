# Rush Management App

A recruitment management app for a 242-member fraternity chapter. It replaces the shared spreadsheet the chapter used each rush, which broke every year when dozens of brothers edited it at once.

**Try the demo:** open the app with `?demo` at the end of the address. Demo data is made up and stays on your device. Demo role codes include `front_door`, `kitchen`, `war_room` and `rush_chair`.

## What it does

Rush night moves each potential new member (PNM) through the house: front door → kitchen → living room → waiting room → interviews → bid decision. Each brother signs in with his role's code and sees only the screens his role needs.

| Role | What he does in the app |
|---|---|
| Front door | Checks PNMs in with a photo, phone, grad year and legacy info, and follows each guy through the night |
| Kitchen / Living Room | Rates each PNM 1–4 after talking with him |
| Room check-in/out | Logs moves between rooms and handles move requests |
| Interviewer | Scores Value, Commitment and Ferda interviews with comments |
| Floor master / War room | Watch the whole house live, send PNMs to open interview rooms, and assign brothers to roles |
| Rush chair | Everything above, plus bid decisions, role codes and setup |

## How it's built

- **Front end:** one HTML, CSS and JavaScript page, no build step. Works on phones.
- **Database:** [Supabase](https://supabase.com) (PostgreSQL). Each room, brother, role, PNM, move, score and interview is its own row, so 150 brothers can work at once without overwriting each other.
- **Live updates:** Supabase Realtime pushes every change to every signed-in phone.
- **Security:**
  - Role codes are stored only as bcrypt hashes and checked inside the database.
  - Row-level security means nothing is readable until a device signs in with a valid code. Access expires after 24 hours.
  - A database trigger blocks anyone but the rush chair (and the front door) from recording bid decisions.
  - Changing a role's code signs out everyone using the old code.

## Setup

1. Create a Supabase project. The free plan is enough for one chapter.
2. In **Authentication → Sign In / Providers**, turn on **Allow anonymous sign-ins**. Each phone gets a private session; the role code decides what it can do.
3. In **Authentication → Rate Limits**, raise the anonymous sign-in limit. On rush night many phones share the house Wi-Fi, so they all come from one IP address.
4. Open `supabase/schema.sql`, change `CHANGE-ME` at the bottom to the rush chair's code, then run the whole file in the **SQL Editor**.
5. In `index.html`, paste the project's **publishable (anon) key** into `SUPABASE_KEY`. Never use the secret or `service_role` key here.
6. Host `index.html` anywhere static, such as GitHub Pages.
7. Sign in with the rush chair's code, add your name, then set every other role's code and add brothers in **Setup**.

Free Supabase projects pause after a week of low activity. Before rush week, open the Supabase dashboard and resume the project if it's paused; the data comes back.
