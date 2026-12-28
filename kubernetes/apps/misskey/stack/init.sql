-- Keep the application role out of the cluster-wide administrator group.
\getenv password MISSKEY_PASSWORD
SET log_min_error_statement = 'panic';
CREATE ROLE misskey LOGIN PASSWORD :'password';
CREATE DATABASE misskey OWNER misskey;
ALTER ROLE postgres PASSWORD NULL;
