-- The first rule compared each altitude with the 15 around it and missed longer errors: a phone can
-- repeat the same wrong altitude for ten readings or more.

-- Splits the altitudes wherever they jump more than 50 m between two readings, then drops every
-- stretch of under 60 readings that lies beside a longer one. Mirrored in the app.
create or replace function private.clean_altitudes(alt float8[]) returns float8[]
language sql immutable as $$
  with marked as (
    select i, v, count(*) filter (where jump) over (order by i) stretch
    from (select i, v, abs(v - lag(v) over (order by i)) > 50 jump
      from unnest(alt) with ordinality u(v, i) where v is not null) j),
  sizes as (
    select stretch, n, greatest(lag(n) over (order by stretch), lead(n) over (order by stretch)) beside
    from (select stretch, count(*) n from marked group by stretch) c)
  select array_agg(case when s.n >= 60 or s.beside is null or s.beside <= s.n then u.v end order by u.i)
  from unnest(alt) with ordinality u(v, i) left join marked m on m.i = u.i left join sizes s on s.stretch = m.stretch $$;

select private.repair_climb();
