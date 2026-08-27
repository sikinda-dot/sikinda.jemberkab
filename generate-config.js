// generate-config.js
// Dijalankan otomatis oleh Vercel saat proses build (lihat "buildCommand" di vercel.json,
// dan "scripts.build" di package.json).
//
// Tugasnya: membaca Environment Variables SUPABASE_URL & SUPABASE_ANON_KEY yang Anda set
// di dashboard Vercel (Project Settings -> Environment Variables), lalu menulisnya ke
// file config.js di root project. File index.html memuat config.js ini SEBELUM kode
// utama dijalankan, sehingga aplikasi otomatis terhubung ke Supabase Anda.
//
// Jika Environment Variables belum diset di Vercel, script ini tetap akan sukses berjalan
// (tidak menggagalkan build) — aplikasi nantinya memakai SUPABASE_FALLBACK_CONFIG yang
// tertanam langsung di index.html sebagai cadangan.
//
// CATATAN PENTING soal lokasi file yang ditulis:
// Vercel selalu menjalankan "npm run build" dari ROOT project (working directory-nya
// adalah root repo), berapa pun dalamnya file script ini diletakkan di dalam repo.
// Karena itu path output di bawah sengaja memakai process.cwd() (working directory saat
// build berjalan) — BUKAN __dirname (lokasi file script ini) — supaya config.js SELALU
// tertulis tepat di root project & sejajar dengan index.html, baik file ini diletakkan
// langsung di root repo (generate-config.js) maupun di dalam folder scripts/
// (scripts/generate-config.js). Memakai __dirname + '..' di sini berisiko menulis
// config.js di LUAR folder project saat file diletakkan di root, yang pada build
// sandbox Vercel akan membuat langkah build gagal/error.

const fs = require('fs');
const path = require('path');

const url = process.env.SUPABASE_URL || '';
const anonKey = process.env.SUPABASE_ANON_KEY || '';

const outPath = path.join(process.cwd(), 'config.js');

const content = `// File ini dibuat OTOMATIS oleh generate-config.js saat build di Vercel.
// JANGAN edit manual — perubahan akan tertimpa pada deploy berikutnya.
// Untuk mengubah nilai di bawah, ubah Environment Variables SUPABASE_URL dan
// SUPABASE_ANON_KEY di Project Settings -> Environment Variables pada dashboard Vercel,
// lalu redeploy.
window.__SUPABASE_CONFIG__ = {
  url: ${JSON.stringify(url)},
  anonKey: ${JSON.stringify(anonKey)}
};
`;

try {
  fs.writeFileSync(outPath, content, 'utf8');
} catch (err) {
  // Jangan sampai kegagalan menulis config.js menggagalkan seluruh proses build/deploy —
  // aplikasi tetap bisa berjalan lewat SUPABASE_FALLBACK_CONFIG di index.html.
  console.error('[generate-config] Gagal menulis config.js:', err.message);
  console.error('[generate-config] Build tetap dilanjutkan — aplikasi akan memakai SUPABASE_FALLBACK_CONFIG bawaan di index.html.');
  process.exit(0);
}

if (url && anonKey) {
  console.log('[generate-config] config.js berhasil dibuat di ' + outPath + ' dari Environment Variables Vercel.');
} else {
  console.log('[generate-config] SUPABASE_URL / SUPABASE_ANON_KEY belum diset di Vercel — config.js dibuat kosong di ' + outPath + ', aplikasi akan memakai SUPABASE_FALLBACK_CONFIG bawaan di index.html.');
}
