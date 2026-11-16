create unique index production_one_running on private.production_jobs(mode) where mode='live' and status='printing';
