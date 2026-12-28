-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261120205302  name: calendario_medico_260b

create or replace function app.initials(p_name text)
returns text language sql immutable set search_path to '' as $$
  select coalesce((select string_agg(upper(left(w, 1)) || '.', ' ' order by o)
                     from (select w, row_number() over (order by o) o, count(*) over () c
                             from unnest(regexp_split_to_array(trim(coalesce(p_name, '')), '\s+')) with ordinality as t(w, o)
                            where w ~ '^[[:alpha:]]') x
                    where o = 1 or o = c), '—');
$$;
