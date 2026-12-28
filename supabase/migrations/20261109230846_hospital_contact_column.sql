-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230846  name: hospital_contact_column

-- Flujo hospitalario: contacto, guardado atómico, supervisión y aviso interno.
alter table public.hospital_reports add column patient_phone text;
alter table public.hospital_reports add constraint hospital_reports_phone_length check (patient_phone is null or length(trim(patient_phone)) <= 20);


notify pgrst,'reload schema';
