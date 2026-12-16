create table public.teams (
  id int primary key,            -- id de equipo en API-Football
  name text not null,            -- nombre en la web (p. ej. "Celta Fortuna")
  api_name text not null,
  league int not null,           -- 140 = LaLiga, 141 = Segunda (Hypermotion)
  updated_at timestamptz default now()
);
create table public.players (
  id int primary key,            -- id de jugador en API-Football
  name text not null,
  team_id int references public.teams(id),
  pos text not null check (pos in ('POR','DEF','MED','DEL')),
  price numeric(4,1) not null default 4.0,
  active boolean not null default true,
  updated_at timestamptz default now()
);
create table public.fixtures (
  id int primary key,
  league int not null,
  round text,
  kickoff timestamptz,
  status text,
  home_id int, away_id int,
  home_goals int, away_goals int,
  processed boolean not null default false,
  updated_at timestamptz default now()
);
create table public.player_stats (
  fixture_id int references public.fixtures(id) on delete cascade,
  player_id int not null,
  team_id int,
  kickoff timestamptz,
  pos text,
  minutes int default 0,
  goals int default 0, assists int default 0,
  conceded int default 0, saves int default 0,
  yellow int default 0, red int default 0,
  pen_saved int default 0, pen_missed int default 0,
  rating numeric(4,2),
  points int not null default 0,
  primary key (fixture_id, player_id)
);
create index on public.player_stats (player_id);
create index on public.player_stats (kickoff);
create index on public.fixtures (processed, status);
create table public.sync_log (
  id bigserial primary key,
  ran_at timestamptz default now(),
  requests int,
  summary jsonb
);
alter table public.teams enable row level security;
alter table public.players enable row level security;
alter table public.fixtures enable row level security;
alter table public.player_stats enable row level security;
alter table public.sync_log enable row level security;
-- Sin políticas a propósito: solo la función (service role) y el administrador leen y escriben.

create view public.player_totals with (security_invoker = true) as
select p.id, p.name, t.name as team, t.league, p.pos, p.price, p.active,
       coalesce(sum(s.points),0)::int as points,
       count(s.fixture_id) filter (where s.minutes > 0)::int as played
from public.players p
left join public.teams t on t.id = p.team_id
left join public.player_stats s on s.player_id = p.id
group by p.id, t.name, t.league;
