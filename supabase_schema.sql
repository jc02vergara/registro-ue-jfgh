-- Estudiantes (lista oficial 2026-2027)
create table if not exists public.ue_estudiantes (
  cedula      text primary key,
  nombres     text not null,
  curso       text not null,
  created_at  timestamptz not null default now()
);

-- Registros de datos enviados por representantes (histórico; el último es el vigente)
create table if not exists public.ue_registros (
  id                         bigint generated always as identity primary key,
  cedula_estudiante          text not null references public.ue_estudiantes(cedula),
  fecha_nacimiento           date not null,
  domicilio_referencia       text not null,
  nombre_padre               text,
  nombre_madre               text,
  telefono_representante     text not null,
  representante_tipo         text not null check (representante_tipo in ('PADRE','MADRE','OTRO')),
  representante_nombre       text not null,
  representante_parentesco   text,
  created_at                 timestamptz not null default now()
);
create index if not exists ue_registros_cedula_idx on public.ue_registros(cedula_estudiante, created_at desc);

alter table public.ue_estudiantes enable row level security;
alter table public.ue_registros   enable row level security;
-- Sin políticas para anon: nadie puede listar ni leer las tablas desde la web.

-- Consulta puntual por cédula (solo devuelve nombre y curso)
create or replace function public.ue_buscar_estudiante(p_cedula text)
returns table (nombres text, curso text, ya_registrado boolean)
language sql
security definer
set search_path = public
as $$
  select e.nombres, e.curso,
         exists (select 1 from public.ue_registros r where r.cedula_estudiante = e.cedula)
  from public.ue_estudiantes e
  where e.cedula = upper(trim(p_cedula))
  limit 1;
$$;

-- Registro validado
create or replace function public.ue_registrar_datos(
  p_cedula text,
  p_fecha_nacimiento date,
  p_domicilio text,
  p_padre text,
  p_madre text,
  p_telefono text,
  p_rep_tipo text,
  p_rep_nombre text,
  p_rep_parentesco text
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ced text := upper(trim(p_cedula));
  v_id  bigint;
  v_tel text := regexp_replace(coalesce(p_telefono,''), '\D', '', 'g');
begin
  if not exists (select 1 from public.ue_estudiantes where cedula = v_ced) then
    raise exception 'Cédula no encontrada';
  end if;
  if p_fecha_nacimiento is null or p_fecha_nacimiento < date '1990-01-01' or p_fecha_nacimiento > current_date then
    raise exception 'Fecha de nacimiento inválida';
  end if;
  if length(trim(coalesce(p_domicilio,''))) < 5 then
    raise exception 'Domicilio requerido';
  end if;
  if v_tel !~ '^0\d{8,9}$' then
    raise exception 'Teléfono inválido';
  end if;
  if upper(p_rep_tipo) not in ('PADRE','MADRE','OTRO') then
    raise exception 'Tipo de representante inválido';
  end if;
  if length(trim(coalesce(p_rep_nombre,''))) < 3 then
    raise exception 'Nombre del representante requerido';
  end if;

  insert into public.ue_registros (
    cedula_estudiante, fecha_nacimiento, domicilio_referencia, nombre_padre, nombre_madre,
    telefono_representante, representante_tipo, representante_nombre, representante_parentesco)
  values (
    v_ced, p_fecha_nacimiento, left(trim(p_domicilio), 500),
    nullif(left(upper(trim(coalesce(p_padre,''))), 150), ''),
    nullif(left(upper(trim(coalesce(p_madre,''))), 150), ''),
    v_tel, upper(p_rep_tipo), left(upper(trim(p_rep_nombre)), 150),
    nullif(left(upper(trim(coalesce(p_rep_parentesco,''))), 60), ''))
  returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.ue_buscar_estudiante(text) from public;
revoke all on function public.ue_registrar_datos(text,date,text,text,text,text,text,text,text) from public;
grant execute on function public.ue_buscar_estudiante(text) to anon, authenticated;
grant execute on function public.ue_registrar_datos(text,date,text,text,text,text,text,text,text) to anon, authenticated;

-- Vista para la institución: último registro por estudiante, con curso (solo visible en el panel / service role)
create or replace view public.ue_reporte with (security_invoker = true) as
select e.curso, e.nombres, e.cedula,
       r.fecha_nacimiento, r.domicilio_referencia, r.nombre_padre, r.nombre_madre,
       r.telefono_representante, r.representante_tipo, r.representante_nombre,
       r.representante_parentesco, r.created_at as registrado_en
from public.ue_estudiantes e
left join lateral (
  select * from public.ue_registros x where x.cedula_estudiante = e.cedula
  order by x.created_at desc limit 1
) r on true;
revoke all on public.ue_reporte from anon, authenticated;
