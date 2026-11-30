-- Memorama ético: ejecutar una vez en Supabase > SQL Editor.
-- Las tablas privadas no se exponen a la API. Los RPC son la única vía de escritura.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table if not exists private.games (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-HJ-NP-Z2-9]{5}$'),
  admin_token_hash bytea not null,
  player1_name text,
  player1_token_hash bytea,
  player2_name text,
  player2_token_hash bytea,
  status text not null default 'waiting' check (status in ('waiting', 'active', 'finished')),
  turn_player smallint not null default 1 check (turn_player in (1, 2)),
  player1_score integer not null default 0 check (player1_score >= 0),
  player2_score integer not null default 0 check (player2_score >= 0),
  cards jsonb not null default '[]'::jsonb,
  selected_cards uuid[] not null default '{}',
  mismatch_since timestamptz,
  found_pairs integer not null default 0 check (found_pairs between 0 and 8),
  winner smallint check (winner in (0, 1, 2)),
  created_at timestamptz not null default now()
);
alter table private.games enable row level security;
revoke all on private.games from public, anon, authenticated;

-- Este feed solo revela un UUID aleatorio y cuándo cambió. El estado se recupera
-- mediante game_snapshot, que comprueba el token privado de cada espectador/jugador.
create table if not exists public.game_pings (
  game_id uuid primary key,
  touched_at timestamptz not null default now()
);
alter table public.game_pings enable row level security;
drop policy if exists "Anyone can receive game change signals" on public.game_pings;
create policy "Anyone can receive game change signals"
  on public.game_pings for select to anon, authenticated using (true);
revoke all on public.game_pings from public, anon, authenticated;
grant select on public.game_pings to anon, authenticated;

create or replace function private.ping_game()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.game_pings(game_id, touched_at)
  values (new.id, now())
  on conflict (game_id) do update set touched_at = excluded.touched_at;
  return new;
end;
$$;
revoke all on function private.ping_game() from public, anon, authenticated;
drop trigger if exists games_ping_after_change on private.games;
create trigger games_ping_after_change
after insert or update on private.games
for each row execute function private.ping_game();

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
revoke all on function private.new_deck() from public, anon, authenticated;

create or replace function public.create_game()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_token text := encode(extensions.gen_random_bytes(24), 'hex');
  v_id uuid;
  v_chars constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
begin
  loop
    select string_agg(substr(v_chars, 1 + floor(random() * length(v_chars))::integer, 1), '')
      into v_code from generate_series(1, 5);
    begin
      insert into private.games(code, admin_token_hash)
      values (v_code, extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'))
      returning id into v_id;
      exit;
    exception when unique_violation then
      -- Un código nuevo si los cinco caracteres ya están ocupados.
    end;
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'token', v_token);
end;
$$;

create or replace function public.join_game(p_code text, p_name text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  g private.games%rowtype;
  v_number smallint;
begin
  if p_token is null or length(p_token) < 32 then raise exception 'Token de jugador no válido.'; end if;
  if p_name is null or length(trim(p_name)) < 1 or length(trim(p_name)) > 30 then
    raise exception 'Escribe un nombre de 1 a 30 caracteres.';
  end if;
  select * into g from private.games where code = upper(trim(p_code)) for update;
  if not found then raise exception 'No existe una partida con ese código.'; end if;
  if g.status <> 'waiting' then raise exception 'Esta partida ya comenzó.'; end if;
  if g.player1_token_hash is null then v_number := 1;
  elsif g.player2_token_hash is null then v_number := 2;
  else raise exception 'La partida ya tiene dos jugadores.';
  end if;
  if extensions.digest(convert_to(p_token, 'UTF8'), 'sha256') = g.player1_token_hash then
    raise exception 'Cada jugador debe entrar con su propio enlace.';
  end if;
  if v_number = 1 then
    update private.games set player1_name = trim(p_name), player1_token_hash = extensions.digest(convert_to(p_token, 'UTF8'), 'sha256') where id = g.id;
  else
    update private.games set player2_name = trim(p_name), player2_token_hash = extensions.digest(convert_to(p_token, 'UTF8'), 'sha256') where id = g.id;
  end if;
  return jsonb_build_object('id', g.id, 'player_number', v_number);
end;
$$;

create or replace function public.start_game(p_code text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare g private.games%rowtype;
begin
  select * into g from private.games where code = upper(trim(p_code)) for update;
  if not found or p_token is null or g.admin_token_hash <> extensions.digest(convert_to(p_token, 'UTF8'), 'sha256') then
    raise exception 'No tienes permiso para iniciar esta partida.';
  end if;
  if g.status <> 'waiting' or g.player1_token_hash is null or g.player2_token_hash is null then
    raise exception 'Se necesitan dos jugadores para iniciar.';
  end if;
  update private.games set status = 'active', turn_player = 1, player1_score = 0, player2_score = 0,
    cards = private.new_deck(), selected_cards = '{}', mismatch_since = null, found_pairs = 0, winner = null where id = g.id;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.game_snapshot(p_code text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  g private.games%rowtype;
  v_hash bytea;
  v_role smallint := null;
  v_cards jsonb;
  v_pairs jsonb;
begin
  if p_token is null then raise exception 'Token requerido.'; end if;
  v_hash := extensions.digest(convert_to(p_token, 'UTF8'), 'sha256');
  select * into g from private.games where code = upper(trim(p_code));
  if not found then raise exception 'No existe una partida con ese código.'; end if;
  if g.admin_token_hash = v_hash then v_role := 0;
  elsif g.player1_token_hash = v_hash then v_role := 1;
  elsif g.player2_token_hash = v_hash then v_role := 2;
  else raise exception 'Este enlace no tiene acceso a la partida.';
  end if;
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', c.value->>'id',
      'text', case when (c.value->>'matched')::boolean or (c.value->>'id')::uuid = any(g.selected_cards) then c.value->>'text' else null end,
      'matched', (c.value->>'matched')::boolean,
      'face_up', (c.value->>'matched')::boolean or (c.value->>'id')::uuid = any(g.selected_cards)
    ) order by c.ordinality
  ), '[]'::jsonb) into v_cards
  from jsonb_array_elements(g.cards) with ordinality c(value, ordinality);
  select coalesce(jsonb_agg(jsonb_build_object('term', found.term, 'definition', found.definition) order by found.pair_id), '[]'::jsonb)
    into v_pairs
  from (
    select c.value->>'pair_id' as pair_id,
      max(c.value->>'text') filter (where c.value->>'kind' = 'concepto') as term,
      max(c.value->>'text') filter (where c.value->>'kind' = 'definición') as definition
    from jsonb_array_elements(g.cards) c(value)
    where (c.value->>'matched')::boolean
    group by c.value->>'pair_id'
  ) found;
  return jsonb_build_object(
    'id', g.id, 'code', g.code, 'status', g.status, 'turn_player', g.turn_player,
    'player1_name', g.player1_name, 'player2_name', g.player2_name,
    'player1_score', g.player1_score, 'player2_score', g.player2_score,
    'cards', v_cards, 'found_pairs', g.found_pairs, 'found_pairs_list', v_pairs,
    'winner', g.winner, 'viewer_player_number', v_role
  );
end;
$$;

create or replace function public.play_card(p_code text, p_token text, p_card_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  g private.games%rowtype;
  v_hash bytea;
  v_player smallint;
  v_pair_id text;
  v_first_pair text;
  v_first_id uuid;
  v_index integer;
  v_first_index integer;
  v_cards jsonb;
  v_score1 integer;
  v_score2 integer;
  v_found integer;
  v_winner smallint;
begin
  v_hash := extensions.digest(convert_to(coalesce(p_token, ''), 'UTF8'), 'sha256');
  select * into g from private.games where code = upper(trim(p_code)) for update;
  if not found then raise exception 'No existe esta partida.'; end if;
  if g.player1_token_hash = v_hash then v_player := 1;
  elsif g.player2_token_hash = v_hash then v_player := 2;
  else raise exception 'Solo los jugadores pueden voltear cartas.';
  end if;
  if g.status <> 'active' then raise exception 'La partida no está activa.'; end if;
  if g.turn_player <> v_player then raise exception 'Espera tu turno.'; end if;
  if cardinality(g.selected_cards) >= 2 then raise exception 'Espera a que se resuelva la pareja.'; end if;
  select ordinality::integer, value->>'pair_id' into v_index, v_pair_id
  from jsonb_array_elements(g.cards) with ordinality deck(value, ordinality)
  where value->>'id' = p_card_id::text;
  if v_index is null then raise exception 'No se encontró esa carta.'; end if;
  if (g.cards->(v_index - 1)->>'matched')::boolean or p_card_id = any(g.selected_cards) then
    raise exception 'Esa carta ya está descubierta.';
  end if;
  if cardinality(g.selected_cards) = 0 then
    update private.games set selected_cards = array[p_card_id], mismatch_since = null where id = g.id;
    return jsonb_build_object('ok', true, 'pair', false);
  end if;
  v_first_id := g.selected_cards[1];
  select ordinality::integer, value->>'pair_id' into v_first_index, v_first_pair
  from jsonb_array_elements(g.cards) with ordinality deck(value, ordinality)
  where value->>'id' = v_first_id::text;
  if v_pair_id = v_first_pair then
    select jsonb_agg(case when (item->>'id')::uuid in (v_first_id, p_card_id) then jsonb_set(item, '{matched}', 'true'::jsonb) else item end order by ordinality)
      into v_cards from jsonb_array_elements(g.cards) with ordinality d(item, ordinality);
    v_score1 := g.player1_score + case when v_player = 1 then 1 else 0 end;
    v_score2 := g.player2_score + case when v_player = 2 then 1 else 0 end;
    v_found := g.found_pairs + 1;
    v_winner := case when v_found < 8 then null when v_score1 = v_score2 then 0 when v_score1 > v_score2 then 1 else 2 end;
    update private.games set cards = v_cards, selected_cards = '{}', mismatch_since = null, found_pairs = v_found,
      player1_score = v_score1, player2_score = v_score2,
      status = case when v_found = 8 then 'finished' else status end, winner = v_winner where id = g.id;
    return jsonb_build_object('ok', true, 'pair', true);
  end if;
  update private.games set selected_cards = array[v_first_id, p_card_id], mismatch_since = now() where id = g.id;
  return jsonb_build_object('ok', true, 'pair', false);
end;
$$;

create or replace function public.resolve_mismatch(p_code text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare g private.games%rowtype; v_hash bytea; v_player smallint;
begin
  v_hash := extensions.digest(convert_to(coalesce(p_token, ''), 'UTF8'), 'sha256');
  select * into g from private.games where code = upper(trim(p_code)) for update;
  if not found then raise exception 'No existe esta partida.'; end if;
  if g.player1_token_hash = v_hash then v_player := 1;
  elsif g.player2_token_hash = v_hash then v_player := 2;
  else raise exception 'Solo un jugador puede resolver la pareja.';
  end if;
  if cardinality(g.selected_cards) <> 2 then return jsonb_build_object('ok', true, 'resolved', false); end if;
  if g.mismatch_since is null or now() < g.mismatch_since + interval '1 second' then
    raise exception 'Espera un momento para que ambos vean las cartas.';
  end if;
  update private.games set selected_cards = '{}', mismatch_since = null, turn_player = case when turn_player = 1 then 2 else 1 end where id = g.id;
  return jsonb_build_object('ok', true, 'resolved', true);
end;
$$;

-- Las funciones privilegiadas solo se ejecutan con los tokens comprobados en su cuerpo.
revoke all on function public.create_game() from public, authenticated;
revoke all on function public.join_game(text, text, text) from public, authenticated;
revoke all on function public.start_game(text, text) from public, authenticated;
revoke all on function public.game_snapshot(text, text) from public, authenticated;
revoke all on function public.play_card(text, text, uuid) from public, authenticated;
revoke all on function public.resolve_mismatch(text, text) from public, authenticated;
grant execute on function public.create_game() to anon;
grant execute on function public.join_game(text, text, text) to anon;
grant execute on function public.start_game(text, text) to anon;
grant execute on function public.game_snapshot(text, text) to anon;
grant execute on function public.play_card(text, text, uuid) to anon;
grant execute on function public.resolve_mismatch(text, text) to anon;

-- Supabase Realtime > Postgres Changes: habilita el feed público sin incluir el tablero.
do $$ begin
  alter publication supabase_realtime add table public.game_pings;
exception when duplicate_object then null;
end $$;

