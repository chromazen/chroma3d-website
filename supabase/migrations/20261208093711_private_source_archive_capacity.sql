-- Original catalogue STLs are retained byte-for-byte inside verified ZIP/LZMA
-- archives. Stay below the Free-plan global limit; no customer upload, MIME,
-- public-access or RLS settings are relaxed.
update storage.buckets set file_size_limit=50000000
where id='digital-products' and public=false;
