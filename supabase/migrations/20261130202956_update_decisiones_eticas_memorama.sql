create or replace function private.new_deck()
returns jsonb
language sql
volatile
set search_path = ''
as $$
  with pairs(pair_id, term, definition) as (
    values
      ('1', '¿Qué son las decisiones éticas?', 'Proceso de elegir cómo actuar, distinguir entre lo correcto y lo incorrecto y considerar cómo afectan nuestras acciones a los demás.'),
      ('2', 'Identificar', 'Reconocer la situación o el problema que requiere una decisión.'),
      ('3', 'Analizar', 'Considerar las opciones disponibles y las posibles consecuencias de cada una.'),
      ('4', 'Evaluar', 'Valorar cuál alternativa es la más justa y responsable.'),
      ('5', 'Decidir', 'Elegir la mejor opción y asumir sus consecuencias.'),
      ('6', 'Factores que influyen', 'Valores personales, normas y políticas de la organización, leyes y reglamentos.'),
      ('7', 'Importancia y beneficios', 'Fortalece la responsabilidad social, genera confianza y favorece la sostenibilidad. También ayuda a proteger a las personas y cuidar la imagen y el crecimiento de la organización.'),
      ('8', 'Caso Volkswagen (2015)', 'Se descubrió software en ciertos vehículos diésel que reconocía las pruebas de emisiones. En las pruebas mostraba resultados dentro de las normas, pero en el uso normal podía emitir muchos más contaminantes. Decisiones así pueden causar pérdida de confianza, sanciones legales y pérdidas económicas.')
  ),
  expanded as (
    select p.pair_id, val as text, kind
    from pairs p
    cross join lateral (values (p.term, 'concepto'), (p.definition, 'definición')) as item(val, kind)
  ),
  numbered as (
    select gen_random_uuid() as id, pair_id, text, kind, random() as shuffle
    from expanded
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'pair_id', pair_id, 'text', text, 'kind', kind, 'matched', false) order by shuffle), '[]'::jsonb)
  from numbered;
$$;
