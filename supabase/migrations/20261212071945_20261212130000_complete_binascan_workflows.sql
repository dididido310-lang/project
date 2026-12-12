/*
# Complete BinaScan workflow, approval, access, history, and reporting model

1. Purpose
- Completes the functional model described by the BinaScan requirements and preserves all existing tables and records.
- Adds account approval, multi-role users, multi-organization membership, professional verification, expiring building access, detailed defect locations, temporal observations, AI review history, configurable rules, and report metadata.

2. New tables
- `user_roles`: separate application roles from the legacy profile role; supports multiple roles per user.
- `organization_members`: supports membership in several organizations.
- `professional_verifications`: stores professional validation requests and document references.
- `defect_classification_history`: immutable history of AI proposals and human corrections.
- `defect_observations`: dated observations, measurements, photos, repairs, and closure evidence.
- `ai_analysis`: persisted bilingual AI/preliminary analysis records.
- `app_settings`: configurable decisions that were left open in the requirements document.

3. Modified tables
- `profiles`: account approval status, professional profile information, and verification metadata.
- `building_access`: validity dates, status, revocation, and authorization notes.
- `buildings`: owner defaults to the authenticated user.
- `defects`: precise location fields, urgent/closed states, observations, and closure metadata.
- `defect_photos`: capture date and storage path.
- `ai_results`: proposed priority and professional review fields.
- `reports`: preliminary-report fields, warnings, recommended priority, professional validation, and export metadata.
- `audit_log`: previous and new values for sensitive changes.

4. Security
- Revokes anonymous Data API access from private application tables.
- Keeps protected data limited to approved authenticated accounts.
- Uses SECURITY DEFINER helpers with a fixed search path for role, approval, organization, and building authorization checks.
- Sensitive role, account, verification, and signature changes are performed by audited functions.
- Creates private inspection photo storage with user-folder policies.

5. Important notes
- Pending, rejected, and suspended accounts can only read their own profile and cannot access protected workflows.
- A report is preliminary until explicitly validated or signed by an authorized and professionally verified engineer/expert.
- Configuration rows document requirements that still need a product-owner decision rather than inventing a policy.
*/

ALTER TABLE profiles ADD COLUMN IF NOT EXISTS account_status text NOT NULL DEFAULT 'pending';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS professional_title text NOT NULL DEFAULT '';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS professional_status text NOT NULL DEFAULT 'not_required';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS approved_at timestamptz;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS approved_by uuid REFERENCES auth.users(id);
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS rejection_reason text NOT NULL DEFAULT '';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS avatar_url text NOT NULL DEFAULT '';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_account_status_check') THEN
    ALTER TABLE profiles ADD CONSTRAINT profiles_account_status_check CHECK (account_status IN ('pending','approved','rejected','suspended'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_professional_status_check') THEN
    ALTER TABLE profiles ADD CONSTRAINT profiles_professional_status_check CHECK (professional_status IN ('not_required','pending','approved','rejected','revoked'));
  END IF;
END $$;

ALTER TABLE buildings ALTER COLUMN owner_id SET DEFAULT auth.uid();
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS starts_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS expires_at timestamptz;
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'active';
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS revoked_at timestamptz;
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS revoked_by uuid REFERENCES auth.users(id);
ALTER TABLE building_access ADD COLUMN IF NOT EXISTS notes text NOT NULL DEFAULT '';
ALTER TABLE building_access ALTER COLUMN granted_by SET DEFAULT auth.uid();

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'building_access_access_type_check') THEN
    ALTER TABLE building_access DROP CONSTRAINT building_access_access_type_check;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'building_access_access_type_check') THEN
    ALTER TABLE building_access ADD CONSTRAINT building_access_access_type_check CHECK (access_type IN ('view','evaluate','edit'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'building_access_status_check') THEN
    ALTER TABLE building_access ADD CONSTRAINT building_access_status_check CHECK (status IN ('active','revoked','expired'));
  END IF;
END $$;

ALTER TABLE defects ALTER COLUMN declared_by SET DEFAULT auth.uid();
ALTER TABLE defects ADD COLUMN IF NOT EXISTS floor text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS room text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS facade text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS wall text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS ceiling text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS structural_element text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS plan_position jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE defects ADD COLUMN IF NOT EXISTS latitude numeric;
ALTER TABLE defects ADD COLUMN IF NOT EXISTS longitude numeric;
ALTER TABLE defects ADD COLUMN IF NOT EXISTS observations text NOT NULL DEFAULT '';
ALTER TABLE defects ADD COLUMN IF NOT EXISTS closed_at timestamptz;
ALTER TABLE defects ADD COLUMN IF NOT EXISTS closed_by uuid REFERENCES auth.users(id);
ALTER TABLE defects ADD COLUMN IF NOT EXISTS closure_notes text NOT NULL DEFAULT '';
ALTER TABLE defect_photos ADD COLUMN IF NOT EXISTS storage_path text NOT NULL DEFAULT '';
ALTER TABLE defect_photos ADD COLUMN IF NOT EXISTS captured_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE ai_results ADD COLUMN IF NOT EXISTS proposed_priority text NOT NULL DEFAULT 'medium';
ALTER TABLE ai_results ADD COLUMN IF NOT EXISTS reviewed_by uuid REFERENCES auth.users(id);
ALTER TABLE ai_results ADD COLUMN IF NOT EXISTS reviewed_at timestamptz;
ALTER TABLE ai_results ADD COLUMN IF NOT EXISTS reviewer_notes text NOT NULL DEFAULT '';
ALTER TABLE reports ADD COLUMN IF NOT EXISTS is_preliminary boolean NOT NULL DEFAULT true;
ALTER TABLE reports ADD COLUMN IF NOT EXISTS ai_confidence numeric;
ALTER TABLE reports ADD COLUMN IF NOT EXISTS ai_priority text;
ALTER TABLE reports ADD COLUMN IF NOT EXISTS warnings text NOT NULL DEFAULT '';
ALTER TABLE reports ADD COLUMN IF NOT EXISTS consultation_recommended boolean NOT NULL DEFAULT false;
ALTER TABLE reports ADD COLUMN IF NOT EXISTS validated_by uuid REFERENCES auth.users(id);
ALTER TABLE reports ADD COLUMN IF NOT EXISTS validated_at timestamptz;
ALTER TABLE reports ADD COLUMN IF NOT EXISTS validation_notes text NOT NULL DEFAULT '';
ALTER TABLE reports ADD COLUMN IF NOT EXISTS export_path text NOT NULL DEFAULT '';
ALTER TABLE reports ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE audit_log ADD COLUMN IF NOT EXISTS previous_values jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE audit_log ADD COLUMN IF NOT EXISTS new_values jsonb NOT NULL DEFAULT '{}'::jsonb;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'defects_priority_check') THEN
    ALTER TABLE defects DROP CONSTRAINT defects_priority_check;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'defects_priority_check') THEN
    ALTER TABLE defects ADD CONSTRAINT defects_priority_check CHECK (priority IN ('low','medium','high','urgent'));
  END IF;
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'defects_status_check') THEN
    ALTER TABLE defects DROP CONSTRAINT defects_status_check;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'defects_status_check') THEN
    ALTER TABLE defects ADD CONSTRAINT defects_status_check CHECK (status IN ('pending','under_review','assigned','in_progress','resolved','closed','rejected'));
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS user_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('particulier','proprietaire','acheteur','technicien','ingenieur','expert','gestionnaire_immobilier','gestionnaire_commune','gestionnaire_institution','entreprise','entrepreneur','admin','service_ia')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, role)
);

CREATE TABLE IF NOT EXISTS organization_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  member_role text NOT NULL DEFAULT 'member',
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('pending','active','suspended','removed')),
  joined_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, user_id)
);

CREATE TABLE IF NOT EXISTS professional_verifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  professional_role text NOT NULL CHECK (professional_role IN ('technicien','ingenieur','expert')),
  credential_type text NOT NULL DEFAULT '',
  document_path text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','revoked')),
  submitted_at timestamptz NOT NULL DEFAULT now(),
  reviewed_at timestamptz,
  reviewed_by uuid REFERENCES auth.users(id),
  review_notes text NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS defect_classification_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  defect_id uuid NOT NULL REFERENCES defects(id) ON DELETE CASCADE,
  source text NOT NULL CHECK (source IN ('ai','technician','engineer','expert','system')),
  classification text NOT NULL DEFAULT '',
  category_id uuid REFERENCES defect_categories(id),
  priority text NOT NULL DEFAULT 'medium' CHECK (priority IN ('low','medium','high','urgent')),
  confidence numeric,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS defect_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  defect_id uuid NOT NULL REFERENCES defects(id) ON DELETE CASCADE,
  inspection_id uuid REFERENCES inspections(id) ON DELETE SET NULL,
  photo_path text NOT NULL DEFAULT '',
  photo_url text NOT NULL DEFAULT '',
  measurement_label text NOT NULL DEFAULT '',
  measurement_value text NOT NULL DEFAULT '',
  measurement_unit text NOT NULL DEFAULT '',
  observations text NOT NULL DEFAULT '',
  repair_documented text NOT NULL DEFAULT '',
  observed_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id)
);

CREATE TABLE IF NOT EXISTS ai_analysis (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  building_id uuid REFERENCES buildings(id) ON DELETE SET NULL,
  defect_id uuid REFERENCES defects(id) ON DELETE SET NULL,
  photo_url text NOT NULL DEFAULT '',
  photo_path text NOT NULL DEFAULT '',
  analysis_result jsonb NOT NULL DEFAULT '{}'::jsonb,
  detected_defects jsonb NOT NULL DEFAULT '[]'::jsonb,
  severity text NOT NULL DEFAULT 'low' CHECK (severity IN ('low','medium','high','critical')),
  confidence numeric NOT NULL DEFAULT 0,
  proposed_priority text NOT NULL DEFAULT 'medium' CHECK (proposed_priority IN ('low','medium','high','urgent')),
  summary text NOT NULL DEFAULT '',
  summary_fr text NOT NULL DEFAULT '',
  recommendation text NOT NULL DEFAULT '',
  engine text NOT NULL DEFAULT 'preliminary',
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','completed','reviewed','rejected')),
  created_by uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
  reviewed_by uuid REFERENCES auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS app_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  setting_key text NOT NULL UNIQUE,
  setting_value jsonb NOT NULL DEFAULT '{}'::jsonb,
  description text NOT NULL DEFAULT '',
  updated_by uuid REFERENCES auth.users(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO app_settings (setting_key, setting_value, description) VALUES
 ('building_required_fields', '{"name":true,"city":true,"address":false,"year_built":false}'::jsonb, 'Champs obligatoires des bâtiments à valider'),
 ('photo_limits', '{"minimum":1,"maximum":10}'::jsonb, 'Nombre minimal et maximal de photos à valider'),
 ('sharing_rules', '{"default_expiry_days":30,"owner_can_revoke":true}'::jsonb, 'Règles de partage à valider'),
 ('report_validation_rules', '{"professional_signature_required":true,"engineer_or_expert_only":true}'::jsonb, 'Règles de validation et signature à valider'),
 ('defect_closure_rules', '{"verification_required":true,"required_measurement":false}'::jsonb, 'Conditions de clôture des défauts à valider'),
 ('priority_rules', '{"low_max":0.25,"medium_max":0.55,"high_max":0.8,"urgent_min":0.8}'::jsonb, 'Critères de priorité à valider')
ON CONFLICT (setting_key) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_user_roles_user ON user_roles(user_id);
CREATE INDEX IF NOT EXISTS idx_org_members_user ON organization_members(user_id);
CREATE INDEX IF NOT EXISTS idx_professional_verifications_user ON professional_verifications(user_id);
CREATE INDEX IF NOT EXISTS idx_classification_history_defect ON defect_classification_history(defect_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_defect_observations_defect ON defect_observations(defect_id, observed_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_analysis_created_by ON ai_analysis(created_by, created_at DESC);

CREATE OR REPLACE FUNCTION has_role(p_role text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM user_roles WHERE user_id = auth.uid() AND role = p_role)
    OR EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = p_role);
$$;

CREATE OR REPLACE FUNCTION is_approved()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND account_status = 'approved' AND active = true);
$$;

CREATE OR REPLACE FUNCTION is_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT is_approved() AND (has_role('admin'));
$$;

CREATE OR REPLACE FUNCTION get_current_role()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE((SELECT role FROM profiles WHERE id = auth.uid()), 'particulier');
$$;

CREATE OR REPLACE FUNCTION my_organization_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT organization_id FROM profiles WHERE id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION is_professionally_verified(p_role text DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT is_approved() AND EXISTS (
    SELECT 1 FROM professional_verifications v
    WHERE v.user_id = auth.uid() AND v.status = 'approved'
      AND (p_role IS NULL OR v.professional_role = p_role)
  );
$$;

CREATE OR REPLACE FUNCTION can_access_building(p_building_id uuid, p_access_type text DEFAULT 'view')
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT is_approved() AND EXISTS (
    SELECT 1 FROM buildings b
    WHERE b.id = p_building_id AND (
      b.owner_id = auth.uid() OR is_admin()
      OR EXISTS (SELECT 1 FROM organization_members om WHERE om.organization_id = b.organization_id AND om.user_id = auth.uid() AND om.status = 'active')
      OR (b.organization_id IS NOT NULL AND b.organization_id = my_organization_id())
      OR EXISTS (
        SELECT 1 FROM building_access ba
        WHERE ba.building_id = b.id AND ba.user_id = auth.uid() AND ba.status = 'active'
          AND ba.starts_at <= now() AND (ba.expires_at IS NULL OR ba.expires_at > now())
          AND CASE WHEN p_access_type = 'edit' THEN ba.access_type = 'edit'
                   WHEN p_access_type = 'evaluate' THEN ba.access_type IN ('evaluate','edit')
                   ELSE ba.access_type IN ('view','evaluate','edit') END
      )
    )
  );
$$;

CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE requested_role text := COALESCE(NEW.raw_user_meta_data->>'role', 'particulier');
BEGIN
  IF requested_role NOT IN ('particulier','technicien','ingenieur','gestionnaire','entreprise','admin') THEN requested_role := 'particulier'; END IF;
  INSERT INTO profiles (id, email, full_name, role, language, account_status, professional_status)
  VALUES (NEW.id, COALESCE(NEW.email,''), COALESCE(NEW.raw_user_meta_data->>'full_name',''), requested_role, COALESCE(NEW.raw_user_meta_data->>'language','ar'), 'pending', CASE WHEN requested_role IN ('technicien','ingenieur') THEN 'pending' ELSE 'not_required' END)
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO user_roles (user_id, role) VALUES (NEW.id, requested_role) ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_user();

CREATE OR REPLACE FUNCTION set_user_role(p_user_id uuid, p_role text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT is_admin() OR p_role NOT IN ('particulier','technicien','ingenieur','gestionnaire','entreprise','admin') THEN RAISE EXCEPTION 'Not authorized'; END IF;
  INSERT INTO user_roles (user_id, role) VALUES (p_user_id, p_role) ON CONFLICT DO NOTHING;
  UPDATE profiles SET role = p_role, professional_status = CASE WHEN p_role IN ('technicien','ingenieur') THEN 'pending' ELSE professional_status END, updated_at = now() WHERE id = p_user_id;
  INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_values) VALUES (auth.uid(), 'set_role', 'profiles', p_user_id::text, jsonb_build_object('role',p_role));
END;
$$;
REVOKE EXECUTE ON FUNCTION set_user_role(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION set_user_role(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION review_account(p_user_id uuid, p_status text, p_reason text DEFAULT '')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE old_status text;
BEGIN
  IF NOT is_admin() OR p_status NOT IN ('pending','approved','rejected','suspended') THEN RAISE EXCEPTION 'Not authorized'; END IF;
  SELECT account_status INTO old_status FROM profiles WHERE id = p_user_id;
  UPDATE profiles SET account_status = p_status, active = (p_status = 'approved'), approved_at = CASE WHEN p_status = 'approved' THEN now() ELSE approved_at END, approved_by = CASE WHEN p_status = 'approved' THEN auth.uid() ELSE approved_by END, rejection_reason = p_reason, updated_at = now() WHERE id = p_user_id;
  INSERT INTO audit_log (user_id, action, entity_type, entity_id, previous_values, new_values) VALUES (auth.uid(), 'review_account', 'profiles', p_user_id::text, jsonb_build_object('account_status',old_status), jsonb_build_object('account_status',p_status,'reason',p_reason));
END;
$$;
REVOKE EXECUTE ON FUNCTION review_account(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION review_account(uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION review_professional_verification(p_verification_id uuid, p_status text, p_notes text DEFAULT '')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE target_user uuid;
BEGIN
  IF NOT is_admin() OR p_status NOT IN ('pending','approved','rejected','revoked') THEN RAISE EXCEPTION 'Not authorized'; END IF;
  SELECT user_id INTO target_user FROM professional_verifications WHERE id = p_verification_id;
  UPDATE professional_verifications SET status = p_status, reviewed_at = now(), reviewed_by = auth.uid(), review_notes = p_notes WHERE id = p_verification_id;
  UPDATE profiles SET professional_status = p_status, updated_at = now() WHERE id = target_user;
  INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_values) VALUES (auth.uid(), 'review_professional_verification', 'professional_verifications', p_verification_id::text, jsonb_build_object('status',p_status,'user_id',target_user));
END;
$$;
REVOKE EXECUTE ON FUNCTION review_professional_verification(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION review_professional_verification(uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION sign_report(p_report_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT (has_role('ingenieur') OR has_role('expert')) OR NOT is_professionally_verified(NULL) THEN RAISE EXCEPTION 'Not authorized to sign reports'; END IF;
  UPDATE reports SET signed_by = auth.uid(), signed_at = now(), status = 'signed', is_preliminary = false, validated_by = auth.uid(), validated_at = now() WHERE id = p_report_id;
  INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_values) VALUES (auth.uid(), 'sign_report', 'reports', p_report_id::text, jsonb_build_object('status','signed'));
END;
$$;
REVOKE EXECUTE ON FUNCTION sign_report(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION sign_report(uuid) TO authenticated;

REVOKE ALL ON organizations, building_types, defect_categories, profiles, buildings, building_access, defects, defect_photos, ai_results, inspections, inspection_measurements, reports, corrections, correction_proofs, audit_log, pathology_items, user_roles, organization_members, professional_verifications, defect_classification_history, defect_observations, ai_analysis, app_settings FROM anon;
GRANT SELECT ON building_types, defect_categories, pathology_items TO authenticated;
GRANT SELECT, UPDATE (full_name, phone, language, updated_at, avatar_url, professional_title) ON profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE ON organizations, buildings, building_access, defects, defect_photos, inspections, inspection_measurements, reports, corrections, correction_proofs TO authenticated;
GRANT SELECT ON audit_log TO authenticated;
GRANT SELECT ON user_roles, organization_members, professional_verifications, defect_classification_history, defect_observations, ai_analysis TO authenticated;
GRANT INSERT ON professional_verifications, defect_observations TO authenticated;
GRANT UPDATE (photo_path, photo_url, defect_id) ON ai_analysis TO authenticated;
GRANT SELECT, UPDATE ON app_settings TO authenticated;
GRANT SELECT, INSERT, UPDATE ON ai_analysis TO service_role;
GRANT SELECT, INSERT, UPDATE ON audit_log TO service_role;
GRANT SELECT ON pathology_items TO service_role;

DROP POLICY IF EXISTS "bt_select_all" ON building_types;
CREATE POLICY "bt_select_all" ON building_types FOR SELECT TO authenticated USING (is_approved());
DROP POLICY IF EXISTS "dc_select_all" ON defect_categories;
CREATE POLICY "dc_select_all" ON defect_categories FOR SELECT TO authenticated USING (is_approved());
DROP POLICY IF EXISTS "pi_select_all" ON pathology_items;
CREATE POLICY "pi_select_all" ON pathology_items FOR SELECT TO authenticated USING (is_approved());

DROP POLICY IF EXISTS "profiles_select" ON profiles;
CREATE POLICY "profiles_select" ON profiles FOR SELECT TO authenticated USING (id = auth.uid() OR is_admin() OR (is_approved() AND organization_id = my_organization_id()));
DROP POLICY IF EXISTS "profiles_update_own" ON profiles;
CREATE POLICY "profiles_update_own" ON profiles FOR UPDATE TO authenticated USING (id = auth.uid()) WITH CHECK (id = auth.uid());

DROP POLICY IF EXISTS "org_select_member" ON organizations;
CREATE POLICY "org_select_member" ON organizations FOR SELECT TO authenticated USING (is_admin() OR (is_approved() AND (id = my_organization_id() OR created_by = auth.uid() OR EXISTS (SELECT 1 FROM organization_members om WHERE om.organization_id = organizations.id AND om.user_id = auth.uid() AND om.status = 'active'))));
DROP POLICY IF EXISTS "org_insert_admin_gest" ON organizations;
CREATE POLICY "org_insert_admin_gest" ON organizations FOR INSERT TO authenticated WITH CHECK (is_admin() OR (is_approved() AND (has_role('gestionnaire') OR has_role('gestionnaire_immobilier') OR has_role('gestionnaire_commune') OR has_role('gestionnaire_institution'))));
DROP POLICY IF EXISTS "org_update_admin_gest" ON organizations;
CREATE POLICY "org_update_admin_gest" ON organizations FOR UPDATE TO authenticated USING (is_admin() OR (is_approved() AND created_by = auth.uid())) WITH CHECK (is_admin() OR (is_approved() AND created_by = auth.uid()));

DROP POLICY IF EXISTS "buildings_select" ON buildings;
CREATE POLICY "buildings_select" ON buildings FOR SELECT TO authenticated USING (can_access_building(id,'view'));
DROP POLICY IF EXISTS "buildings_insert" ON buildings;
CREATE POLICY "buildings_insert" ON buildings FOR INSERT TO authenticated WITH CHECK (is_approved() AND (owner_id = auth.uid() OR is_admin() OR organization_id = my_organization_id()));
DROP POLICY IF EXISTS "buildings_update" ON buildings;
CREATE POLICY "buildings_update" ON buildings FOR UPDATE TO authenticated USING (can_access_building(id,'edit') OR is_admin()) WITH CHECK (is_approved() AND (owner_id = auth.uid() OR is_admin() OR organization_id = my_organization_id()));

DROP POLICY IF EXISTS "baccess_select" ON building_access;
CREATE POLICY "baccess_select" ON building_access FOR SELECT TO authenticated USING (is_admin() OR user_id = auth.uid() OR EXISTS (SELECT 1 FROM buildings b WHERE b.id = building_access.building_id AND b.owner_id = auth.uid()));
DROP POLICY IF EXISTS "baccess_insert" ON building_access;
CREATE POLICY "baccess_insert" ON building_access FOR INSERT TO authenticated WITH CHECK (is_admin() OR (is_approved() AND EXISTS (SELECT 1 FROM buildings b WHERE b.id = building_access.building_id AND b.owner_id = auth.uid())));
DROP POLICY IF EXISTS "baccess_update" ON building_access;
CREATE POLICY "baccess_update" ON building_access FOR UPDATE TO authenticated USING (is_admin() OR EXISTS (SELECT 1 FROM buildings b WHERE b.id = building_access.building_id AND b.owner_id = auth.uid())) WITH CHECK (is_admin() OR EXISTS (SELECT 1 FROM buildings b WHERE b.id = building_access.building_id AND b.owner_id = auth.uid()));
DROP POLICY IF EXISTS "baccess_delete" ON building_access;
CREATE POLICY "baccess_delete" ON building_access FOR DELETE TO authenticated USING (is_admin() OR EXISTS (SELECT 1 FROM buildings b WHERE b.id = building_access.building_id AND b.owner_id = auth.uid()));

DROP POLICY IF EXISTS "defects_select" ON defects;
CREATE POLICY "defects_select" ON defects FOR SELECT TO authenticated USING (can_access_building(building_id,'view') OR declared_by = auth.uid() OR is_admin());
DROP POLICY IF EXISTS "defects_insert" ON defects;
CREATE POLICY "defects_insert" ON defects FOR INSERT TO authenticated WITH CHECK (can_access_building(building_id,'evaluate') OR is_admin());
DROP POLICY IF EXISTS "defects_update" ON defects;
CREATE POLICY "defects_update" ON defects FOR UPDATE TO authenticated USING (can_access_building(building_id,'edit') OR declared_by = auth.uid() OR is_admin()) WITH CHECK (can_access_building(building_id,'edit') OR declared_by = auth.uid() OR is_admin());

DROP POLICY IF EXISTS "dphotos_select" ON defect_photos;
CREATE POLICY "dphotos_select" ON defect_photos FOR SELECT TO authenticated USING (is_admin() OR uploaded_by = auth.uid() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = defect_photos.defect_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "dphotos_insert" ON defect_photos;
CREATE POLICY "dphotos_insert" ON defect_photos FOR INSERT TO authenticated WITH CHECK (is_approved() AND (uploaded_by = auth.uid() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = defect_photos.defect_id AND can_access_building(d.building_id,'edit'))));

DROP POLICY IF EXISTS "ai_select" ON ai_results;
CREATE POLICY "ai_select" ON ai_results FOR SELECT TO authenticated USING (is_admin() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = ai_results.defect_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "ai_insert" ON ai_results;
CREATE POLICY "ai_insert" ON ai_results FOR INSERT TO authenticated WITH CHECK (is_admin() OR (is_approved() AND EXISTS (SELECT 1 FROM defects d WHERE d.id = ai_results.defect_id AND can_access_building(d.building_id,'evaluate'))));
DROP POLICY IF EXISTS "ai_update" ON ai_results;
CREATE POLICY "ai_update" ON ai_results FOR UPDATE TO authenticated USING (is_admin() OR reviewed_by = auth.uid()) WITH CHECK (is_admin() OR reviewed_by = auth.uid());

DROP POLICY IF EXISTS "insp_select" ON inspections;
CREATE POLICY "insp_select" ON inspections FOR SELECT TO authenticated USING (is_admin() OR assigned_to = auth.uid() OR assigned_by = auth.uid() OR can_access_building(building_id,'view'));
DROP POLICY IF EXISTS "insp_insert" ON inspections;
CREATE POLICY "insp_insert" ON inspections FOR INSERT TO authenticated WITH CHECK (is_approved() AND (is_admin() OR can_access_building(building_id,'edit')));
DROP POLICY IF EXISTS "insp_update" ON inspections;
CREATE POLICY "insp_update" ON inspections FOR UPDATE TO authenticated USING (is_admin() OR assigned_to = auth.uid() OR assigned_by = auth.uid() OR can_access_building(building_id,'edit')) WITH CHECK (is_approved() AND (is_admin() OR assigned_to = auth.uid() OR assigned_by = auth.uid() OR can_access_building(building_id,'edit')));

DROP POLICY IF EXISTS "im_select" ON inspection_measurements;
CREATE POLICY "im_select" ON inspection_measurements FOR SELECT TO authenticated USING (is_admin() OR created_by = auth.uid() OR EXISTS (SELECT 1 FROM inspections i WHERE i.id = inspection_measurements.inspection_id AND can_access_building(i.building_id,'view')));
DROP POLICY IF EXISTS "im_insert" ON inspection_measurements;
CREATE POLICY "im_insert" ON inspection_measurements FOR INSERT TO authenticated WITH CHECK (is_approved() AND (created_by = auth.uid() OR EXISTS (SELECT 1 FROM inspections i WHERE i.id = inspection_measurements.inspection_id AND i.assigned_to = auth.uid())));
DROP POLICY IF EXISTS "im_update" ON inspection_measurements;
CREATE POLICY "im_update" ON inspection_measurements FOR UPDATE TO authenticated USING (is_admin() OR created_by = auth.uid()) WITH CHECK (is_admin() OR created_by = auth.uid());

DROP POLICY IF EXISTS "reports_select" ON reports;
CREATE POLICY "reports_select" ON reports FOR SELECT TO authenticated USING (is_admin() OR created_by = auth.uid() OR signed_by = auth.uid() OR can_access_building(building_id,'view'));
DROP POLICY IF EXISTS "reports_insert" ON reports;
CREATE POLICY "reports_insert" ON reports FOR INSERT TO authenticated WITH CHECK (is_approved() AND (created_by = auth.uid() OR is_admin()));
DROP POLICY IF EXISTS "reports_update" ON reports;
CREATE POLICY "reports_update" ON reports FOR UPDATE TO authenticated USING (is_admin() OR created_by = auth.uid() OR signed_by = auth.uid()) WITH CHECK (is_approved() AND (is_admin() OR created_by = auth.uid() OR signed_by = auth.uid()));

DROP POLICY IF EXISTS "corr_select" ON corrections;
CREATE POLICY "corr_select" ON corrections FOR SELECT TO authenticated USING (is_admin() OR company_id = auth.uid() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = corrections.defect_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "corr_insert" ON corrections;
CREATE POLICY "corr_insert" ON corrections FOR INSERT TO authenticated WITH CHECK (is_approved() AND (company_id = auth.uid() OR is_admin() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = corrections.defect_id AND can_access_building(d.building_id,'edit'))));
DROP POLICY IF EXISTS "corr_update" ON corrections;
CREATE POLICY "corr_update" ON corrections FOR UPDATE TO authenticated USING (is_admin() OR company_id = auth.uid() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = corrections.defect_id AND can_access_building(d.building_id,'edit'))) WITH CHECK (is_approved() AND (is_admin() OR company_id = auth.uid() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = corrections.defect_id AND can_access_building(d.building_id,'edit'))));

DROP POLICY IF EXISTS "cproof_select" ON correction_proofs;
CREATE POLICY "cproof_select" ON correction_proofs FOR SELECT TO authenticated USING (is_admin() OR uploaded_by = auth.uid() OR EXISTS (SELECT 1 FROM corrections c JOIN defects d ON d.id = c.defect_id WHERE c.id = correction_proofs.correction_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "cproof_insert" ON correction_proofs;
CREATE POLICY "cproof_insert" ON correction_proofs FOR INSERT TO authenticated WITH CHECK (is_approved() AND (uploaded_by = auth.uid() OR is_admin()));

DROP POLICY IF EXISTS "audit_select" ON audit_log;
CREATE POLICY "audit_select" ON audit_log FOR SELECT TO authenticated USING (is_admin() OR user_id = auth.uid());
DROP POLICY IF EXISTS "audit_insert" ON audit_log;
CREATE POLICY "audit_insert" ON audit_log FOR INSERT TO authenticated WITH CHECK (false);

ALTER TABLE user_roles ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON user_roles TO authenticated;
DROP POLICY IF EXISTS "user_roles_select" ON user_roles;
CREATE POLICY "user_roles_select" ON user_roles FOR SELECT TO authenticated USING (user_id = auth.uid() OR is_admin());
DROP POLICY IF EXISTS "user_roles_insert" ON user_roles;
CREATE POLICY "user_roles_insert" ON user_roles FOR INSERT TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "user_roles_update" ON user_roles;
CREATE POLICY "user_roles_update" ON user_roles FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "user_roles_delete" ON user_roles;
CREATE POLICY "user_roles_delete" ON user_roles FOR DELETE TO authenticated USING (is_admin());

ALTER TABLE organization_members ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON organization_members TO authenticated;
DROP POLICY IF EXISTS "org_members_select" ON organization_members;
CREATE POLICY "org_members_select" ON organization_members FOR SELECT TO authenticated USING (is_admin() OR user_id = auth.uid() OR organization_id = my_organization_id());
DROP POLICY IF EXISTS "org_members_insert" ON organization_members;
CREATE POLICY "org_members_insert" ON organization_members FOR INSERT TO authenticated WITH CHECK (is_admin() OR organization_id = my_organization_id());
DROP POLICY IF EXISTS "org_members_update" ON organization_members;
CREATE POLICY "org_members_update" ON organization_members FOR UPDATE TO authenticated USING (is_admin() OR organization_id = my_organization_id()) WITH CHECK (is_admin() OR organization_id = my_organization_id());
DROP POLICY IF EXISTS "org_members_delete" ON organization_members;
CREATE POLICY "org_members_delete" ON organization_members FOR DELETE TO authenticated USING (is_admin() OR organization_id = my_organization_id());

ALTER TABLE professional_verifications ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT ON professional_verifications TO authenticated;
DROP POLICY IF EXISTS "professional_select" ON professional_verifications;
CREATE POLICY "professional_select" ON professional_verifications FOR SELECT TO authenticated USING (is_admin() OR user_id = auth.uid());
DROP POLICY IF EXISTS "professional_insert" ON professional_verifications;
CREATE POLICY "professional_insert" ON professional_verifications FOR INSERT TO authenticated WITH CHECK (is_approved() AND user_id = auth.uid());
DROP POLICY IF EXISTS "professional_update" ON professional_verifications;
CREATE POLICY "professional_update" ON professional_verifications FOR UPDATE TO authenticated USING (is_admin() OR user_id = auth.uid()) WITH CHECK (is_admin() OR user_id = auth.uid());
DROP POLICY IF EXISTS "professional_delete" ON professional_verifications;
CREATE POLICY "professional_delete" ON professional_verifications FOR DELETE TO authenticated USING (is_admin() OR user_id = auth.uid());

ALTER TABLE defect_classification_history ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT ON defect_classification_history TO authenticated;
DROP POLICY IF EXISTS "classification_select" ON defect_classification_history;
CREATE POLICY "classification_select" ON defect_classification_history FOR SELECT TO authenticated USING (is_admin() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = defect_classification_history.defect_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "classification_insert" ON defect_classification_history;
CREATE POLICY "classification_insert" ON defect_classification_history FOR INSERT TO authenticated WITH CHECK (is_approved() AND (created_by = auth.uid() OR is_admin()));
DROP POLICY IF EXISTS "classification_update" ON defect_classification_history;
CREATE POLICY "classification_update" ON defect_classification_history FOR UPDATE TO authenticated USING (false) WITH CHECK (false);
DROP POLICY IF EXISTS "classification_delete" ON defect_classification_history;
CREATE POLICY "classification_delete" ON defect_classification_history FOR DELETE TO authenticated USING (false);

ALTER TABLE defect_observations ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT ON defect_observations TO authenticated;
DROP POLICY IF EXISTS "observations_select" ON defect_observations;
CREATE POLICY "observations_select" ON defect_observations FOR SELECT TO authenticated USING (is_admin() OR EXISTS (SELECT 1 FROM defects d WHERE d.id = defect_observations.defect_id AND can_access_building(d.building_id,'view')));
DROP POLICY IF EXISTS "observations_insert" ON defect_observations;
CREATE POLICY "observations_insert" ON defect_observations FOR INSERT TO authenticated WITH CHECK (is_approved() AND created_by = auth.uid() AND EXISTS (SELECT 1 FROM defects d WHERE d.id = defect_observations.defect_id AND can_access_building(d.building_id,'evaluate')));
DROP POLICY IF EXISTS "observations_update" ON defect_observations;
CREATE POLICY "observations_update" ON defect_observations FOR UPDATE TO authenticated USING (is_admin() OR created_by = auth.uid()) WITH CHECK (is_admin() OR created_by = auth.uid());
DROP POLICY IF EXISTS "observations_delete" ON defect_observations;
CREATE POLICY "observations_delete" ON defect_observations FOR DELETE TO authenticated USING (is_admin() OR created_by = auth.uid());

ALTER TABLE ai_analysis ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "ai_analysis_select" ON ai_analysis;
CREATE POLICY "ai_analysis_select" ON ai_analysis FOR SELECT TO authenticated USING (is_admin() OR created_by = auth.uid() OR (building_id IS NOT NULL AND can_access_building(building_id,'view')));
DROP POLICY IF EXISTS "ai_analysis_insert" ON ai_analysis;
CREATE POLICY "ai_analysis_insert" ON ai_analysis FOR INSERT TO authenticated WITH CHECK (is_approved() AND created_by = auth.uid() AND (building_id IS NULL OR can_access_building(building_id,'evaluate')));
DROP POLICY IF EXISTS "ai_analysis_update" ON ai_analysis;
CREATE POLICY "ai_analysis_update" ON ai_analysis FOR UPDATE TO authenticated USING (is_admin() OR created_by = auth.uid()) WITH CHECK (is_admin() OR created_by = auth.uid());
DROP POLICY IF EXISTS "ai_analysis_delete" ON ai_analysis;
CREATE POLICY "ai_analysis_delete" ON ai_analysis FOR DELETE TO authenticated USING (false);

ALTER TABLE app_settings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "settings_select" ON app_settings;
CREATE POLICY "settings_select" ON app_settings FOR SELECT TO authenticated USING (is_admin());
DROP POLICY IF EXISTS "settings_insert" ON app_settings;
CREATE POLICY "settings_insert" ON app_settings FOR INSERT TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "settings_update" ON app_settings;
CREATE POLICY "settings_update" ON app_settings FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "settings_delete" ON app_settings;
CREATE POLICY "settings_delete" ON app_settings FOR DELETE TO authenticated USING (is_admin());

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('inspection-photos', 'inspection-photos', false, 5242880, ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT (id) DO UPDATE SET public = false, file_size_limit = 5242880, allowed_mime_types = ARRAY['image/jpeg','image/png','image/webp'];

DROP POLICY IF EXISTS "inspection_photos_select" ON storage.objects;
CREATE POLICY "inspection_photos_select" ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'inspection-photos' AND (storage.foldername(name))[1] = auth.uid()::text);
DROP POLICY IF EXISTS "inspection_photos_insert" ON storage.objects;
CREATE POLICY "inspection_photos_insert" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'inspection-photos' AND (storage.foldername(name))[1] = auth.uid()::text);
DROP POLICY IF EXISTS "inspection_photos_update" ON storage.objects;
CREATE POLICY "inspection_photos_update" ON storage.objects FOR UPDATE TO authenticated USING (bucket_id = 'inspection-photos' AND (storage.foldername(name))[1] = auth.uid()::text) WITH CHECK (bucket_id = 'inspection-photos' AND (storage.foldername(name))[1] = auth.uid()::text);
DROP POLICY IF EXISTS "inspection_photos_delete" ON storage.objects;
CREATE POLICY "inspection_photos_delete" ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'inspection-photos' AND (storage.foldername(name))[1] = auth.uid()::text);
