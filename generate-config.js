// scripts/generate-config.js
// Dijalankan otomatis oleh Vercel saat proses build (lihat "buildCommand" di vercel.json).
// Tugasnya: membaca Environment Variables SUPABASE_URL & SUPABASE_ANON_KEY yang Anda set
// di dashboard Vercel (Project Settings -> Environment Variables), lalu menulisnya ke
// file config.js di root project. File index.html memuat config.js ini SEBELUM kode
// utama dijalankan, sehingga aplikasi otomatis terhubung ke Supabase Anda.
//
// Jika Environment Variables belum diset di Vercel, script ini tetap akan sukses berjalan
// (tidak menggagalkan build) — aplikasi nantinya memakai SUPABASE_FALLBACK_CONFIG yang
// tertanam langsung di index.html sebagai cadangan.

const fs = require('fs');
const path = require('path');

const url = process.env.SUPABASE_URL || '';
const anonKey = process.env.SUPABASE_ANON_KEY || '';

const outPath = path.join(__dirname, '..', 'config.js');

const content = `// File ini dibuat OTOMATIS oleh scripts/generate-config.js saat build di Vercel.
// JANGAN edit manual — perubahan akan tertimpa pada deploy berikutnya.
// Untuk mengubah nilai di bawah, ubah Environment Variables SUPABASE_URL dan
// SUPABASE_ANON_KEY di Project Settings -> Environment Variables pada dashboard Vercel,
// lalu redeploy.
window.__SUPABASE_CONFIG__ = {
  url: ${JSON.stringify(url)},
  anonKey: ${JSON.stringify(anonKey)}
};
`;

fs.writeFileSync(outPath, content, 'utf8');

if (url && anonKey) {
  console.log('[generate-config] config.js berhasil dibuat dari Environment Variables Vercel.');
} else {
  console.log('[generate-config] SUPABASE_URL / SUPABASE_ANON_KEY belum diset di Vercel — config.js dibuat kosong, aplikasi akan memakai SUPABASE_FALLBACK_CONFIG bawaan di index.html.');
}
