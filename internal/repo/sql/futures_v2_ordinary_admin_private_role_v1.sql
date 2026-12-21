-- Review and apply only by the already-authorized PostgreSQL schema operator.
-- This creates no roles, makes no transfers and grants no access to readers.
-- The pre-created NOLOGIN owner needs only SELECT(login_id,role) on
-- public.admin_profiles. Disable PUBLIC access; authorize the separate reader
-- with SELECT on the view only in a separate operator step.
BEGIN;
CREATE VIEW public.bitdx_futures_v2_private_admin_role_v1
WITH (security_barrier=true) AS
 SELECT DISTINCT login_id,role
 FROM public.admin_profiles WHERE login_id='admin';
ALTER VIEW public.bitdx_futures_v2_private_admin_role_v1
 OWNER TO bitdx_futures_v2_private_admin_role_owner;
REVOKE ALL ON public.bitdx_futures_v2_private_admin_role_v1 FROM PUBLIC;
COMMIT;
