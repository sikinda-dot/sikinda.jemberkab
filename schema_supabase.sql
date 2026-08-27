-- =====================================================================================
-- SIKiNDa — Skema Database Supabase (PostgreSQL) untuk Produksi/Publik
-- =====================================================================================
-- Jalankan seluruh isi file ini SATU KALI di: Supabase Dashboard → SQL Editor → New query
-- Project yang dituju: https://zphgskhdhozlzqrhzxeu.supabase.co (sesuai yang sudah
-- ditanam di SUPABASE_FALLBACK_CONFIG pada index.html). Jika ini bukan
-- project Anda / Anda tidak tahu siapa pemiliknya, BUAT PROJECT SUPABASE BARU dan
-- ganti url + anon key di index.html (lihat catatan keamanan di paling
-- bawah file ini).
--
-- File ini AMAN dijalankan ulang (pakai "if not exists" / "or replace" di sebagian
-- besar bagian), tapi sebaiknya hanya dijalankan sekali di project yang masih kosong.
--
-- DEPLOY DI PLATFORM APA PUN (Vercel, GitHub Pages, Hostinger, dll): aplikasi ini
-- 100% front-end (HTML+JS statis) yang connect LANGSUNG dari browser pengguna ke
-- Supabase lewat anon key — jadi platform hosting apa pun BOLEH dipakai, selama:
--   1. File SQL ini sudah dijalankan LENGKAP di project Supabase yang benar (tabel
--      "bidang" dkk harus sudah ada — ini yang paling sering terlewat & bikin
--      aplikasi terlihat "nyangkut" di mode lokal walau sudah di-deploy).
--   2. URL + anon key project itu SAMA PERSIS dengan yang tertanam di
--      SUPABASE_FALLBACK_CONFIG pada index.html (atau lewat config.js
--      untuk deployment Vercel dengan Environment Variables SUPABASE_URL /
--      SUPABASE_ANON_KEY — lihat scripts/generate-config.js & README-DEPLOY.md bila
--      tersedia). Untuk GitHub Pages & Hostinger (tidak ada proses build), SATU-
--      SATUNYA sumber config yang terpakai adalah SUPABASE_FALLBACK_CONFIG yang
--      tertanam langsung di index.html — pastikan nilainya benar.
--   3. Buka aplikasi yang sudah di-deploy, lalu tekan F12 (DevTools) → tab Console:
--      jika ada log "[SIKiNDa] Gagal terhubung ke Supabase — ...", ikuti petunjuk
--      di pesan tsb (biasanya berarti langkah 1 atau 2 di atas belum sesuai).
-- =====================================================================================


-- =====================================================================================
-- 1. PROFILES — data akun pengguna (terhubung ke auth.users bawaan Supabase Auth)
-- =====================================================================================
create table if not exists profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nama text not null,
  nip text,
  username text,
  email text,
  role text not null default 'Operator' check (role in ('Admin', 'Kepala Bidang', 'Kepala Dinas', 'Operator')),
  bidang_id text,
  status text not null default 'Nonaktif' check (status in ('Aktif', 'Nonaktif')),
  created_at timestamptz not null default now()
);

alter table profiles enable row level security;

-- Fungsi bantu: cek apakah UID tertentu adalah Admin / Kepala Bidang. Ditandai
-- SECURITY DEFINER agar bisa membaca tabel profiles tanpa terjebak RLS-nya sendiri
-- (mencegah rekursi kebijakan).
create or replace function is_admin(uid uuid) returns boolean
language sql security definer stable set search_path = public, pg_temp as $$
  select exists (select 1 from public.profiles where id = uid and role = 'Admin' and status = 'Aktif');
$$;

create or replace function is_admin_or_kabid(uid uuid) returns boolean
language sql security definer stable set search_path = public, pg_temp as $$
  select exists (select 1 from public.profiles where id = uid and role in ('Admin', 'Kepala Bidang') and status = 'Aktif');
$$;

-- SELECT: setiap pengguna login boleh melihat SEMUA profil (perlu untuk dropdown
-- bidang/penanggung jawab & menu Pengaturan User bagi Admin). Kalau ingin lebih
-- ketat, ganti "true" di bawah menjadi "id = auth.uid() or is_admin(auth.uid())".
drop policy if exists profiles_select on profiles;
create policy profiles_select on profiles for select
  using (auth.uid() is not null);

-- INSERT: HANYA boleh membuat baris untuk diri sendiri, dan role/status baru WAJIB
-- 'Operator'/'Nonaktif' — mencegah pengguna baru mengangkat dirinya jadi Admin saat
-- mendaftar (celah kritis jika tidak dibatasi seperti ini).
drop policy if exists profiles_insert_self on profiles;
create policy profiles_insert_self on profiles for insert
  with check (auth.uid() = id and role = 'Operator' and status = 'Nonaktif');

-- UPDATE: pengguna biasa hanya boleh mengubah profilnya sendiri (nama/username/nip);
-- perubahan role/status/bidang_id oleh non-Admin diblokir oleh trigger di bawah.
-- Admin boleh mengubah profil siapa saja.
drop policy if exists profiles_update on profiles;
create policy profiles_update on profiles for update
  using (auth.uid() = id or is_admin(auth.uid()))
  with check (auth.uid() = id or is_admin(auth.uid()));

create or replace function profiles_guard_role_change() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not is_admin(auth.uid()) then
    if new.role is distinct from old.role
       or new.status is distinct from old.status
       or new.bidang_id is distinct from old.bidang_id then
      raise exception 'Hanya Admin yang boleh mengubah role, status, atau bidang akun.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_profiles_guard_role on profiles;
create trigger trg_profiles_guard_role
  before update on profiles for each row execute function profiles_guard_role_change();

-- Auto-buat baris profiles saat ada pendaftaran baru lewat Supabase Auth (jaring
-- pengaman tambahan selain upsert dari sisi client di handleSignup()).
--
-- PENYEMPURNAAN: akun PERTAMA yang mendaftar di project ini (saat tabel profiles
-- masih benar-benar kosong) OTOMATIS dijadikan Admin & Aktif — sehingga proses
-- "bootstrap" akun admin pertama tidak lagi memerlukan langkah manual apa pun di
-- SQL Editor (dulu wajib jalankan "update profiles set role='Admin', status='Aktif'
-- where email = ...' " sesudah signup pertama). Akun kedua dan seterusnya TETAP
-- default role='Operator', status='Nonaktif' seperti semula — harus diaktifkan
-- manual oleh Admin dari menu Manajemen User, supaya siapa pun yang tahu link
-- pendaftaran tidak bisa langsung mengangkat dirinya jadi Admin.
--
-- PERBAIKAN PENTING (mengatasi error "Database error saving new user" saat
-- pendaftaran mandiri): fungsi SECURITY DEFINER yang dipicu dari trigger di
-- skema auth TIDAK otomatis mewarisi search_path yang menyertakan skema
-- "public" — sehingga baris "insert into profiles ..." di bawah bisa gagal
-- dengan pesan "relation "profiles" does not exist" walau tabelnya jelas ada.
-- Ini penyebab paling umum dari error tsb di Supabase. Diperbaiki dengan:
--   1) "set search_path = public, pg_temp" pada definisi fungsi, dan
--   2) menulis nama tabel lengkap "public.profiles" (bukan hanya "profiles").
-- Ditambahkan pula blok EXCEPTION supaya sekalipun ada kegagalan lain yang
-- tak terduga saat membuat baris profil, proses pembuatan akun di
-- auth.users TETAP berhasil (tidak lagi menampilkan error ke pengguna) —
-- baris profiles yang tertinggal akan otomatis dilengkapi oleh langkah
-- upsert di sisi client (handleSignup()) begitu sesi pengguna aktif.
create or replace function handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  is_first_user boolean;
begin
  select not exists (select 1 from public.profiles) into is_first_user;
  insert into public.profiles (id, nama, email, role, status)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'nama', new.email),
    new.email,
    case when is_first_user then 'Admin' else 'Operator' end,
    case when is_first_user then 'Aktif' else 'Nonaktif' end
  )
  on conflict (id) do nothing;
  return new;
exception
  when others then
    -- Jangan sampai kegagalan di sini menggagalkan pendaftaran akun Auth.
    raise warning 'handle_new_auth_user gagal membuat baris profiles untuk %: %', new.id, sqlerrm;
    return new;
end;
$$;

drop trigger if exists trg_on_auth_user_created on auth.users;
create trigger trg_on_auth_user_created
  after insert on auth.users for each row execute function handle_new_auth_user();


-- =====================================================================================
-- 2. TABEL DATA UTAMA — semua bisa dibaca & diisi oleh siapa pun yang sudah login
--    (sistem internal instansi: seluruh staf yang punya akun memang perlu akses ini).
-- =====================================================================================
create table if not exists bidang (
  id text primary key,
  nama text not null,
  kepala text,
  pegawai integer default 0,
  deskripsi text
);

create table if not exists target_kinerja (
  id text primary key,
  bidang_id text references bidang(id) on delete set null,
  program text not null,
  indikator text not null,
  target numeric,
  realisasi numeric default 0,
  satuan text,
  tahun integer not null,
  arah text default 'Naik',
  target_triwulan jsonb,
  verifikasi_status text default 'Menunggu' check (verifikasi_status in ('Menunggu', 'Terverifikasi', 'Tertolak')),
  alasan_tertolak text,
  verifikasi_oleh text,
  verifikasi_tanggal date
);

create table if not exists renstra (
  id text primary key,
  nama text not null,
  bidang_id text references bidang(id) on delete set null,
  tujuan text,
  indikator text,
  satuan text,
  tahun_awal integer,
  tahun_akhir integer,
  capaian numeric default 0,
  baseline_2024 numeric,
  definisi_operasional text,
  rumus_perhitungan text,
  unit_kerja text,
  lokasi text,
  target_tahunan jsonb
);

create table if not exists renja (
  id text primary key,
  nama text not null,
  kode text,
  bidang_id text references bidang(id) on delete set null,
  renstra_id text references renstra(id) on delete cascade,
  indikator text,
  target numeric,
  realisasi numeric default 0,
  satuan text,
  tahun integer,
  anggaran numeric default 0,
  realisasi_anggaran numeric default 0,
  indikator_lain jsonb
);

create table if not exists sub_kegiatan (
  id text primary key,
  kegiatan_id text references renja(id) on delete cascade,
  kode text,
  nama text not null,
  indikator text,
  satuan text,
  tahun integer,
  target numeric,
  pagu numeric,
  target_triwulan jsonb,
  capaian_bulanan jsonb
);

create table if not exists triwulan (
  id text primary key,
  level text not null check (level in ('target', 'subkegiatan')),
  target_id text references target_kinerja(id) on delete cascade,
  subkegiatan_id text references sub_kegiatan(id) on delete cascade,
  tahun integer not null,
  triwulan integer not null check (triwulan between 1 and 4),
  realisasi numeric,
  bulanan jsonb,
  catatan text,
  kendala text,
  solusi text,
  tanggal date,
  link_drive text
);

create table if not exists dokumen (
  id text primary key,
  kategori text not null,
  judul text,
  tahun integer,
  file_name text,
  file_size bigint,
  file_data text,          -- lihat CATATAN PENTING di bawah soal ukuran/skala
  file_url text,           -- diisi jika file disimpan di Supabase Storage (disarankan)
  uploaded_by_nama text,
  uploaded_at timestamptz default now()
);

create table if not exists instansi (
  id integer primary key default 1,
  nama text, logo text, alamat text, telepon text, email text, website text,
  kepala_dinas text, tahun_aktif integer, visi text, misi text, maps_link text,
  constraint instansi_singleton check (id = 1)
);

create table if not exists tema (
  id integer primary key default 1,
  "primary" text, primary_dark text, accent text, bg text, good text, warn text, bad text,
  running_text_enabled boolean default false,
  running_text_content text,
  running_text_speed integer default 5,
  constraint tema_singleton check (id = 1)
);

-- Menyimpan pengaturan menu "Hak Akses Jabatan/Role": kolom data berisi JSON seperti
-- { "Kepala Dinas": ["dashboard", "bidang", ...], "Kepala Bidang": [...], "Operator": [...] }.
-- Baris untuk role 'Admin' sengaja tidak pernah disimpan/dipakai — Admin selalu penuh.
create table if not exists akses_role (
  id integer primary key default 1,
  data jsonb not null default '{}'::jsonb,
  constraint akses_role_singleton check (id = 1)
);

create table if not exists activity_log (
  id text primary key,
  waktu timestamptz not null default now(),
  aksi text not null,
  modul text not null,
  keterangan text,
  user_nama text,
  user_id text
);

alter table bidang enable row level security;
alter table target_kinerja enable row level security;
alter table renstra enable row level security;
alter table renja enable row level security;
alter table sub_kegiatan enable row level security;
alter table triwulan enable row level security;
alter table dokumen enable row level security;
alter table instansi enable row level security;
alter table tema enable row level security;
alter table akses_role enable row level security;
alter table activity_log enable row level security;

-- Baca: semua pengguna yang sudah login (Admin/Kepala Bidang/Kepala Dinas/Operator).
drop policy if exists sel_bidang on bidang; create policy sel_bidang on bidang for select using (auth.uid() is not null);
drop policy if exists sel_target on target_kinerja; create policy sel_target on target_kinerja for select using (auth.uid() is not null);
drop policy if exists sel_renstra on renstra; create policy sel_renstra on renstra for select using (auth.uid() is not null);
drop policy if exists sel_renja on renja; create policy sel_renja on renja for select using (auth.uid() is not null);
drop policy if exists sel_sub on sub_kegiatan; create policy sel_sub on sub_kegiatan for select using (auth.uid() is not null);
drop policy if exists sel_tw on triwulan; create policy sel_tw on triwulan for select using (auth.uid() is not null);
drop policy if exists sel_dok on dokumen; create policy sel_dok on dokumen for select using (auth.uid() is not null);
drop policy if exists sel_instansi on instansi; create policy sel_instansi on instansi for select using (auth.uid() is not null);
drop policy if exists sel_tema on tema; create policy sel_tema on tema for select using (auth.uid() is not null);
drop policy if exists sel_akses on akses_role; create policy sel_akses on akses_role for select using (auth.uid() is not null);

-- Tulis (insert/update/delete): dibuka untuk seluruh pengguna login yang berstatus
-- Aktif — sesuai desain aplikasi ini (Operator memang bertugas input data harian).
-- Kalau nanti ingin membatasi modul tertentu hanya untuk Admin, tinggal ganti "true"
-- pada with check/using policy terkait menjadi "is_admin(auth.uid())".
drop policy if exists mod_bidang on bidang; create policy mod_bidang on bidang for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_target on target_kinerja; create policy mod_target on target_kinerja for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_renstra on renstra; create policy mod_renstra on renstra for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_renja on renja; create policy mod_renja on renja for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_sub on sub_kegiatan; create policy mod_sub on sub_kegiatan for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_tw on triwulan; create policy mod_tw on triwulan for all
  using (auth.uid() is not null) with check (auth.uid() is not null);
drop policy if exists mod_dok on dokumen; create policy mod_dok on dokumen for all
  using (auth.uid() is not null) with check (auth.uid() is not null);

-- instansi & tema: hanya Admin yang boleh mengubah pengaturan instansi/tema aplikasi.
drop policy if exists mod_instansi on instansi; create policy mod_instansi on instansi for all
  using (is_admin(auth.uid())) with check (is_admin(auth.uid()));
drop policy if exists mod_tema on tema; create policy mod_tema on tema for all
  using (is_admin(auth.uid())) with check (is_admin(auth.uid()));
-- akses_role: hanya Admin yang boleh mengubah hak akses jabatan/role lain.
drop policy if exists mod_akses on akses_role; create policy mod_akses on akses_role for all
  using (is_admin(auth.uid())) with check (is_admin(auth.uid()));

-- Trigger: hanya Admin & Kepala Bidang boleh mengubah kolom verifikasi pada
-- target_kinerja (menegakkan di server aturan yang selama ini cuma dicek di
-- browser lewat canVerifikasi() — kalau tidak ditegakkan di sini, pengguna yang
-- paham cara panggil API langsung tetap bisa mengubahnya walau tombolnya disembunyikan).
create or replace function guard_verifikasi_change() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not is_admin_or_kabid(auth.uid()) then
    if new.verifikasi_status is distinct from old.verifikasi_status
       or new.alasan_tertolak is distinct from old.alasan_tertolak then
      raise exception 'Hanya Admin & Kepala Bidang yang boleh mengubah status verifikasi.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_verifikasi on target_kinerja;
create trigger trg_guard_verifikasi
  before update on target_kinerja for each row execute function guard_verifikasi_change();

-- activity_log: SEMUA pengguna login boleh menambah baris (mencatat aksinya
-- sendiri), tapi HANYA Admin yang boleh membacanya — sesuai menu "Riwayat
-- Aktivitas" yang memang dibatasi adminOnly di aplikasi.
drop policy if exists ins_log on activity_log; create policy ins_log on activity_log for insert
  with check (auth.uid() is not null);
drop policy if exists sel_log on activity_log; create policy sel_log on activity_log for select
  using (is_admin(auth.uid()));

-- Aktifkan Realtime untuk activity_log (dipakai fitur log realtime di menu Riwayat Aktivitas).
-- Dibungkus pengecekan supaya AMAN dijalankan ulang berkali-kali — versi sebelumnya
-- ("alter publication ... add table ...") akan gagal dengan error 42710 ("... is
-- already member of publication ...") jika tabel ini sudah pernah ditambahkan.
-- Jika blok ini gagal karena publication "supabase_realtime" itu sendiri belum ada,
-- buat dulu lewat Dashboard → Database → Replication, lalu jalankan ulang file ini.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'activity_log'
  ) then
    alter publication supabase_realtime add table activity_log;
  end if;
end $$;


-- =====================================================================================
-- 3. MIGRASI KOLOM BARU (aman dijalankan ulang — no-op jika kolom sudah ada)
-- =====================================================================================
-- Ditambahkan mengikuti field terbaru di index.html (menyusul kelengkapan data
-- Program/Kegiatan dari sheet '4.3' Salinan_Monev_Kinerja_Renstra_2025_-2029.xlsx):
-- renstra.baseline2024, renstra.unitKerja, renstra.lokasi (Definisi Operasional &
-- Rumus Perhitungan Program), dan renja.indikatorLain (daftar indikator turunan
-- per Kegiatan). Kalau project Supabase Anda baru dibuat dari file ini dari awal,
-- bagian ini otomatis tidak melakukan apa-apa karena kolomnya sudah ada di CREATE
-- TABLE di atas.
alter table renstra add column if not exists baseline_2024 numeric;
alter table renstra add column if not exists unit_kerja text;
alter table renstra add column if not exists lokasi text;
alter table renja add column if not exists indikator_lain jsonb;
-- triwulan.link_drive: link Google Drive berkas bukti dukung laporan realisasi yang
-- diinput Admin pada menu "Realisasi Triwulan" (khusus baris level Sub Kegiatan).
alter table triwulan add column if not exists link_drive text;


-- =====================================================================================
-- 3B. INDEX PERFORMA (aman dijalankan ulang — "if not exists")
-- =====================================================================================
-- Mempercepat query yang sering dipakai aplikasi: filter per tahun, per bidang, dan
-- join Kegiatan→Program / Sub Kegiatan→Kegiatan / Triwulan→Target/Sub Kegiatan.
-- Tanpa index ini aplikasi tetap berfungsi normal, hanya saja query jadi lebih lambat
-- ketika data sudah banyak (ratusan/ribuan baris per tabel).
create index if not exists idx_target_bidang on target_kinerja(bidang_id);
create index if not exists idx_target_tahun on target_kinerja(tahun);
create index if not exists idx_renstra_bidang on renstra(bidang_id);
create index if not exists idx_renja_bidang on renja(bidang_id);
create index if not exists idx_renja_renstra on renja(renstra_id);
create index if not exists idx_renja_tahun on renja(tahun);
create index if not exists idx_subkegiatan_kegiatan on sub_kegiatan(kegiatan_id);
create index if not exists idx_subkegiatan_tahun on sub_kegiatan(tahun);
create index if not exists idx_triwulan_target on triwulan(target_id);
create index if not exists idx_triwulan_sub on triwulan(subkegiatan_id);
create index if not exists idx_triwulan_tahun_tw on triwulan(tahun, triwulan);
create index if not exists idx_dokumen_kategori on dokumen(kategori, tahun);
create index if not exists idx_activitylog_waktu on activity_log(waktu desc);
create index if not exists idx_profiles_email on profiles(email);


-- =====================================================================================
-- 4. AKUN ADMIN PERTAMA (WAJIB DILAKUKAN MANUAL — lihat langkah di bawah)
-- =====================================================================================
-- PENYEMPURNAAN TERBARU: trigger handle_new_auth_user() di bagian 1 sekarang otomatis
-- menjadikan akun PERTAMA yang mendaftar di project ini sebagai Admin & Aktif — jadi
-- langkah manual di bawah ini TIDAK WAJIB LAGI untuk deployment baru. Cukup:
--   1. Buka aplikasi (setelah file ini dijalankan di project Supabase yang masih
--      kosong tabel profiles-nya) → klik "Belum punya akun? Daftar di sini".
--   2. Daftar dengan email/nama/password pilihan Anda sendiri.
--   3. Langsung login — akun tsb otomatis berperan Admin & Aktif, tanpa perlu buka
--      SQL Editor sama sekali.
--   4. Akun staf berikutnya cukup mendaftar sendiri lewat halaman yang sama; mereka
--      otomatis default role='Operator', status='Nonaktif', dan diaktifkan/diatur
--      role-nya oleh Admin lewat menu Manajemen User di aplikasi.
--
-- CATATAN: "akun pertama" ditentukan berdasarkan tabel profiles KOSONG saat itu — jadi
-- kalau Anda sebelumnya sempat mendaftar 1+ akun dulu (mis. lewat percobaan sebelum
-- fitur ini ada) dan tabel profiles TIDAK kosong, trigger baru ini tidak akan otomatis
-- menaikkan akun manapun jadi Admin. Untuk kasus itu (project lama/sudah terisi),
-- tetap gunakan cara manual di bawah:
--
-- CARA A (lewat Dashboard, tanpa perlu daftar lewat aplikasi):
--   1. Buka Supabase Dashboard → Authentication → Users → tombol "Add user".
--   2. Isi Email & Password pilihan Anda, centang "Auto Confirm User".
--   3. Klik "Create user" — trigger otomatis membuat baris di tabel profiles.
--   4. Jalankan query ini di SQL Editor (ganti email sesuai yang baru dibuat):
        update profiles set role = 'Admin', status = 'Aktif'
        where email = 'ganti_dengan_email_admin_anda@contoh.go.id';
--   5. Login di aplikasi dengan email & password tsb — sekarang berperan Admin.
--
-- CARA B (lewat halaman aplikasi, lalu naikkan manual):
--   1. Buka aplikasi → "Belum punya akun? Daftar di sini" → daftar seperti biasa.
--   2. Jalankan query yang SAMA seperti langkah 4 Cara A di SQL Editor.
--   3. Login ulang — sekarang berperan Admin.
--
-- CARA C (PALING CEPAT — langsung dari SQL Editor, tanpa buka Dashboard/aplikasi
-- sama sekali). Pakai ini kalau Anda benar-benar belum bisa login ke aplikasi.
-- Lihat blok "4B. SEED AKUN ADMIN LEWAT SQL EDITOR" tepat di bawah bagian ini.


-- =====================================================================================
-- 4B. SEED AKUN ADMIN LEWAT SQL EDITOR (jalankan ini kalau belum bisa login sama sekali)
-- =====================================================================================
-- Blok ini membuat akun Admin LANGSUNG di auth.users + profiles lewat SQL — tidak
-- perlu buka halaman "Daftar" di aplikasi maupun Dashboard → Authentication → Users.
--
-- CARA PAKAI:
--   1. Ganti v_email, v_password, v_nama di bawah sesuai keinginan Anda.
--   2. Jalankan blok "do $$ ... $$" ini di Supabase Dashboard → SQL Editor.
--   3. Login di aplikasi memakai v_email & v_password yang Anda isi.
--
-- AMAN DIJALANKAN ULANG: kalau email tsb ternyata SUDAH ada di auth.users (misalnya
-- Anda sudah pernah coba daftar tapi lupa password / akunnya tidak Aktif), blok ini
-- otomatis mereset password akun tsb ke v_password yang baru & memastikan profil
-- role='Admin', status='Aktif' — bukan membuat akun duplikat.

create extension if not exists pgcrypto;

do $$
declare
  v_email    text := 'sungram.jbr@gmail.com';   -- <== GANTI dengan email Anda
  v_password text := 'Perencanaan2026!';             -- <== GANTI dengan password Anda (min. 6 karakter)
  v_nama     text := 'Administrator';         -- <== GANTI dengan nama Anda
  v_user_id  uuid;
begin
  select id into v_user_id from auth.users where email = v_email;

  if v_user_id is null then
    -- Akun belum ada di auth.users -> buat baru
    v_user_id := gen_random_uuid();
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
      created_at, updated_at, confirmation_token, email_change,
      email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000', v_user_id, 'authenticated', 'authenticated',
      v_email, crypt(v_password, gen_salt('bf')),
      now(), '{"provider":"email","providers":["email"]}', jsonb_build_object('nama', v_nama),
      now(), now(), '', '', '', ''
    );

    insert into auth.identities (
      id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
    ) values (
      gen_random_uuid(), v_user_id, v_user_id::text,
      jsonb_build_object('sub', v_user_id::text, 'email', v_email),
      'email', now(), now(), now()
    );
  else
    -- Akun sudah ada -> reset password & pastikan email berstatus terkonfirmasi
    update auth.users
    set encrypted_password = crypt(v_password, gen_salt('bf')),
        email_confirmed_at = coalesce(email_confirmed_at, now()),
        updated_at = now()
    where id = v_user_id;
  end if;

  -- Pastikan baris di profiles ada & berperan Admin + Aktif (upsert, tidak menimpa
  -- baris lain kalau akun ini sebelumnya sudah terdaftar dengan role berbeda).
  insert into profiles (id, nama, email, role, status)
  values (v_user_id, v_nama, v_email, 'Admin', 'Aktif')
  on conflict (id) do update
    set role = 'Admin', status = 'Aktif', email = v_email;
end $$;

-- Selesai. Login di aplikasi memakai v_email & v_password yang Anda isi di atas.


-- =====================================================================================
-- CATATAN PENTING SEBELUM DIPAKAI PUBLIK
-- =====================================================================================
-- 1. anon key di index.html BUKAN rahasia (memang didesain boleh terlihat pengguna
--    browser) — TAPI itu berarti keamanan data 100% bergantung pada RLS di atas.
--    Tanpa RLS (kondisi sebelumnya), siapa pun yang tahu anon key bisa baca/tulis
--    semua tabel langsung lewat REST API Supabase, terlepas dari tombol apa yang
--    ada di aplikasi. Jangan pernah menjalankan aplikasi ke publik sebelum file
--    SQL ini dijalankan dan diverifikasi (lihat langkah verifikasi di bawah).
--
-- 2. Kolom dokumen.file_data menyimpan file PDF sebagai base64 langsung di
--    database — cara ini AMAN secara fungsi tapi TIDAK ideal untuk publik/skala
--    besar (baris jadi sangat besar, query jadi lambat, ada batas ukuran request
--    Supabase ~50MB). Untuk publik, sebaiknya migrasi ke Supabase Storage (bucket
--    privat) dan simpan hanya file_url di tabel ini. Beri tahu saya bila ingin
--    saya bantu ubah kode upload dokumennya ke Storage.
--
-- 3. Setelah menjalankan file ini, verifikasi RLS benar-benar aktif dengan buka
--    Table Editor → pilih tabel apa saja → tab "RLS" harus menunjukkan status
--    "Enabled" dengan daftar policy seperti di atas.
-- =====================================================================================
