-- CRAVE guest checkout + admin/courier schema.
-- Run this on a NEW Supabase project. Never expose service_role key in frontend.
create extension if not exists pgcrypto;
create type public.order_status as enum ('pending','confirmed','preparing','picked_up','delivering','delivered','cancelled');

create table public.profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 full_name text, phone text,
 role text not null default 'customer' check(role in ('customer','admin','courier')),
 created_at timestamptz not null default now()
);
create table public.restaurants (
 id uuid primary key default gen_random_uuid(), name text not null, description text,
 image_url text, address text, latitude double precision, longitude double precision,
 is_open boolean not null default true, created_at timestamptz not null default now()
);
create table public.products (
 id uuid primary key default gen_random_uuid(),
 restaurant_id uuid references public.restaurants(id) on delete cascade,
 name text not null, description text, category text, price integer not null check(price>=0),
 image_url text, is_available boolean not null default true, created_at timestamptz not null default now()
);
create table public.orders (
 id uuid primary key default gen_random_uuid(),
 tracking_token text not null unique default encode(gen_random_bytes(16),'hex'),
 customer_name text not null, customer_phone text not null,
 user_id uuid references auth.users(id) on delete set null,
 restaurant_id uuid references public.restaurants(id),
 status public.order_status not null default 'pending',
 total_amount integer not null check(total_amount>=0),
 delivery_address text not null, delivery_latitude double precision, delivery_longitude double precision,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.order_items (
 id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders(id) on delete cascade,
 product_id uuid references public.products(id), product_name text not null,
 quantity integer not null check(quantity>0), unit_price integer not null check(unit_price>=0)
);
create table public.deliveries (
 id uuid primary key default gen_random_uuid(), order_id uuid not null unique references public.orders(id) on delete cascade,
 courier_id uuid references public.profiles(id), picked_up_at timestamptz, delivered_at timestamptz,
 created_at timestamptz not null default now()
);
create table public.driver_locations (
 id bigint generated always as identity primary key, courier_id uuid not null references public.profiles(id) on delete cascade,
 order_id uuid references public.orders(id) on delete cascade, latitude double precision not null,
 longitude double precision not null, recorded_at timestamptz not null default now()
);
create table public.order_status_history (
 id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders(id) on delete cascade,
 status public.order_status not null, note text, created_at timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=''
as $$ begin
 insert into public.profiles(id,full_name) values(new.id,coalesce(new.raw_user_meta_data->>'full_name',''));
 return new;
end; $$;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.restaurants enable row level security;
alter table public.products enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.deliveries enable row level security;
alter table public.driver_locations enable row level security;
alter table public.order_status_history enable row level security;

create policy "public read restaurants" on public.restaurants for select to anon,authenticated using(is_open);
create policy "public read available products" on public.products for select to anon,authenticated using(is_available);
create policy "profile read self" on public.profiles for select to authenticated using(id=(select auth.uid()));
revoke update on public.profiles from authenticated;
grant update(full_name,phone) on public.profiles to authenticated;
create policy "profile update self" on public.profiles for update to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy "admin read all orders" on public.orders for select to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin update orders" on public.orders for update to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin')) with check(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin read order items" on public.order_items for select to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin manage catalog" on public.products for all to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin')) with check(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin manage restaurants" on public.restaurants for all to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin')) with check(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin read deliveries" on public.deliveries for select to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin read locations" on public.driver_locations for select to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));
create policy "admin read history" on public.order_status_history for select to authenticated using(exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'));

-- Guest checkout is RPC-only. Token is secret; only its holder can read that one order.
create or replace function public.create_guest_order(p_customer_name text,p_customer_phone text,p_delivery_address text,p_items jsonb)
returns text language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_order_id uuid; v_token text; v_total integer:=0; v_item jsonb; v_product public.products%rowtype; v_qty integer;
begin
 if length(trim(p_customer_name))<2 or length(trim(p_customer_phone))<6 or length(trim(p_delivery_address))<5 then raise exception 'Мэдээллээ бүрэн оруулна уу'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Сагс хоосон байна'; end if;
 for v_item in select * from jsonb_array_elements(p_items) loop
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and is_available=true;
   if not found then raise exception 'Сонгосон хоол олдсонгүй'; end if;
   v_qty:=(v_item->>'quantity')::integer;
   if v_qty<1 or v_qty>30 then raise exception 'Тоо ширхэг буруу байна'; end if;
   v_total:=v_total+v_product.price*v_qty;
 end loop;
 insert into public.orders(customer_name,customer_phone,total_amount,delivery_address)
 values(trim(p_customer_name),trim(p_customer_phone),v_total,trim(p_delivery_address))
 returning id,tracking_token into v_order_id,v_token;
 for v_item in select * from jsonb_array_elements(p_items) loop
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid;
   v_qty:=(v_item->>'quantity')::integer;
   insert into public.order_items(order_id,product_id,product_name,quantity,unit_price)
   values(v_order_id,v_product.id,v_product.name,v_qty,v_product.price);
 end loop;
 insert into public.order_status_history(order_id,status,note) values(v_order_id,'pending','Захиалга хүлээн авлаа');
 return v_token;
end; $$;
revoke all on function public.create_guest_order(text,text,text,jsonb) from public;
grant execute on function public.create_guest_order(text,text,text,jsonb) to anon,authenticated;

create or replace function public.track_guest_order(p_tracking_token text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_result jsonb;
begin
 select jsonb_build_object('id',o.id,'tracking_token',o.tracking_token,'status',o.status,
 'delivery_address',o.delivery_address,'delivery_latitude',o.delivery_latitude,'delivery_longitude',o.delivery_longitude,
 'total_amount',o.total_amount,'created_at',o.created_at,
 'courier_latitude',(select dl.latitude from public.driver_locations dl where dl.order_id=o.id order by dl.recorded_at desc limit 1),
 'courier_longitude',(select dl.longitude from public.driver_locations dl where dl.order_id=o.id order by dl.recorded_at desc limit 1),
 'history',(select coalesce(jsonb_agg(jsonb_build_object('status',h.status,'note',h.note,'created_at',h.created_at) order by h.created_at),'[]'::jsonb) from public.order_status_history h where h.order_id=o.id))
 into v_result from public.orders o where o.tracking_token=p_tracking_token;
 return v_result;
end; $$;
revoke all on function public.track_guest_order(text) from public;
grant execute on function public.track_guest_order(text) to anon,authenticated;

create or replace function public.admin_update_order_status(p_order_id uuid,p_status public.order_status,p_note text default null)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='admin') then raise exception 'Admin эрх шаардлагатай'; end if;
 update public.orders set status=p_status,updated_at=now() where id=p_order_id;
 if not found then raise exception 'Захиалга олдсонгүй'; end if;
 insert into public.order_status_history(order_id,status,note) values(p_order_id,p_status,coalesce(p_note,p_status::text));
end; $$;
revoke all on function public.admin_update_order_status(uuid,public.order_status,text) from public;
grant execute on function public.admin_update_order_status(uuid,public.order_status,text) to authenticated;

grant usage on schema public to anon,authenticated;
grant select on public.restaurants,public.products to anon,authenticated;
grant select,insert on public.orders,public.order_items to anon,authenticated;
grant select,insert on public.order_status_history to anon,authenticated;
grant select,insert on public.driver_locations to authenticated;
grant select on public.deliveries to authenticated;
grant select,update on public.profiles to authenticated;
grant update on public.orders to authenticated;

alter publication supabase_realtime add table public.orders;
alter publication supabase_realtime add table public.driver_locations;

-- After creating your own Supabase Auth user, promote that account manually:
-- update public.profiles set role='admin' where id=(select id from auth.users where email='YOUR_ADMIN_EMAIL');
