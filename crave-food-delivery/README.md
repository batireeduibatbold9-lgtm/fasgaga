# Crave Food Delivery

Dark-theme React + Vite food ordering starter for GitHub Pages and Supabase.

## Features
- Public menu and guest checkout (no customer account)
- Secret tracking token returned after order placement
- Guest tracking via restricted RPC (does not expose all orders)
- Admin sign-in via Supabase Auth; admin-only order list/status updates
- Ulaanbaatar map and latest courier GPS coordinates when recorded
- Responsive dark UI

## Setup
1. Create a NEW Supabase project.
2. Run `supabase/schema.sql` in SQL Editor.
3. Create an admin user in Supabase Authentication > Users.
4. In SQL Editor promote that account:
   `update public.profiles set role='admin' where id=(select id from auth.users where email='YOUR_ADMIN_EMAIL');`
5. Add restaurant and products (sample below).
6. Copy `.env.example` to `.env`, set Supabase Project URL and Publishable/anon key. Never use service_role key in frontend.
7. Run `npm install`, `npm run dev`.

## Sample catalog
```sql
insert into public.restaurants(name,description,address,latitude,longitude)
values ('Crave Kitchen','Халуун, шинэхэн хоол','Улаанбаатар, Сүхбаатар дүүрэг',47.9184,106.9177);

insert into public.products(restaurant_id,name,description,category,price,image_url)
select id,'Classic Burger','Үхрийн мах, бяслаг','Бургер',18900,'https://images.unsplash.com/photo-1568901346375-23c9450c58cd?w=900'
from public.restaurants where name='Crave Kitchen';
```

## GitHub Pages
Workflow deploys Vite `dist` output. `vite.config.js` base is `/hurgeltiinapp/`.
Add GitHub repository Actions secrets/variables if building with Supabase:
- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_ANON_KEY`
Then enable Settings > Pages > Source: GitHub Actions.

## Important limitations
This starter expects a fresh Supabase project. The SQL is not a migration for an existing schema.
The tracking token acts as a secret bearer credential: customers should keep it private. Use HTTPS only.
The map displays Ulaanbaatar demo center and courier GPS only if your courier app/device writes `driver_locations`. No live GPS device integration is included yet.
Before production, add rate limiting/CAPTCHA for guest checkout and move sensitive operations to server-side Edge Functions; validate delivery coverage and fees.
