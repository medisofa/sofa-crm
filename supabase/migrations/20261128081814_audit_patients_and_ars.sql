-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261128081814  name: audit_patients_and_ars


-- Agrega bitácora a dos tablas sensibles que no la tenían:
-- · patients: datos personales del paciente. Toda modificación debe quedar registrada.
-- · ars: catálogo editable que afecta cobertura, tarifas y reclamaciones.
-- Patrón idéntico al de payments_audit, tariffs_audit, document_rules_audit.

create trigger patients_audit
  after insert or update or delete on public.patients
  for each row execute function app.audit();

create trigger ars_audit
  after insert or update or delete on public.ars
  for each row execute function app.audit();
