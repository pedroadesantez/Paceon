"""Fills the LOCAL test backend with athletes and history, for looking at screens.

    python tool/seed.py EMAIL     add history and followers for this existing test account

Refuses anything but localhost. Never use it on a real project.
"""
import json, math, random, sys, time, urllib.request, uuid

API = 'http://127.0.0.1:54321'; random.seed(7); DAY = 86400_000

def call(path, body=None, token=None, method='POST'):
    h = {'content-type': 'application/json', 'apikey': 'local'}
    if token: h['authorization'] = f'Bearer {token}'
    r = urllib.request.Request(API + path, None if body is None else json.dumps(body).encode(), h, method=method)
    try: return json.loads(urllib.request.urlopen(r, timeout=60).read() or 'null')
    except urllib.error.HTTPError as e: raise SystemExit(f'{path}: {e.read().decode()[:300]}')

def activity(sport, km, days, title, visibility='public', at=(-1.2700, 36.8100), hills=40, text=''):
    v = dict(run=2.9, walk=1.4, ride=7.0, hike=1.0)[sport] * random.uniform(.93, 1.08); step = 5; secs = int(km * 1000 / v)
    start = int(time.time() * 1000) - days * DAY - secs * 1000 - random.randint(1, 5) * 3600_000; r = km * 1000 / (2 * math.pi) * .8; pts = []
    a = random.random() * 6; x = y = 0
    for t in range(0, secs + 1, step):
        a += 2 * math.pi * step / secs + math.sin(t / 97) * .05; s = v * step * (1 + .1 * math.sin(t / 130)); x += math.cos(a) * s; y += math.sin(a) * s
        pts.append([0, start + t * 1000, at[0] + y / 111195, at[1] + x / 111195, 1650 + hills * math.sin(2 * math.pi * t / secs * 2), 5, v])
    return dict(id=str(uuid.uuid4()), sport=sport, title=title, description=text, visibility=visibility, started_ms=start, ended_ms=start + secs * 1000, duration_s=secs, points=pts)

def person(name, user, bio):
    e = f'{user}{int(time.time()) % 100000}@example.com'; call('/auth/v1/signup', dict(email=e, password='passw0rd1'))
    s = call('/auth/v1/verify', dict(email=e, token='123456')); t, i = s['access_token'], s['user']['id']
    call('/rest/v1/profiles', dict(id=i, username=e.split('@')[0], display_name=name, bio=bio, location='Nairobi'), t); return t, i

me = call('/auth/v1/token?grant_type=password', dict(email=sys.argv[1], password='passw0rd1')); T, ME = me['access_token'], me['user']['id']
sync = lambda t, a: call('/rest/v1/rpc/sync_activity', dict(payload=a), t)
plan = [('run', 5.2, 1, 'Karura before work'), ('ride', 24, 3, 'Limuru road'), ('run', 8.1, 5, 'Long one with the club'), ('walk', 3.1, 6, 'Lunch walk'), ('hike', 9.5, 9, 'Ngong Hills'),
        ('run', 6.0, 12, 'Tempo'), ('ride', 31, 16, 'Out to Tigoni'), ('run', 10.3, 20, 'First 10K'), ('walk', 4.2, 24, 'Arboretum'), ('run', 4.8, 31, 'Easy'), ('run', 7.4, 45, 'Hills'), ('ride', 18, 60, 'Spin')]
if len(call(f'/rest/v1/activities?user_id=eq.{ME}&select=id', token=T, method='GET')) < 6:
  for s, km, d, t in plan: sync(T, activity(s, km, d, t, hills=120 if s == 'hike' else 40))
for name, user, bio in (('Wanjiru Kamau', 'wanjiru', 'Trails on weekends'), ('Otieno Odhiambo', 'otieno', 'Commutes by bike'), ('Leila Hassan', 'leila', 'Training for a half marathon')):
    t, i = person(name, user, bio); call('/rest/v1/rpc/follow_user', dict(p_user=ME), t); call('/rest/v1/rpc/follow_user', dict(p_user=i), T)
    for s, km, d, ti in random.sample(plan, 5): sync(t, activity(s, km * random.uniform(.7, 1.3), d, ti, at=(-1.27 + random.uniform(-.03, .03), 36.81 + random.uniform(-.03, .03))))
    mine = call(f'/rest/v1/activities?user_id=eq.{ME}&select=id&order=started_at.desc&limit=4', token=t, method='GET')
    for m in mine: call('/rest/v1/kudos', dict(activity_id=m['id']), t)
    call('/rest/v1/comments', dict(activity_id=mine[0]['id'], body='Good pace on that climb'), t); call('/rest/v1/rpc/send_message', dict(p_to=ME, p_body='Saturday, 6:30 at the gate?'), t)
    act = call(f'/rest/v1/activities?user_id=eq.{i}&select=id,sport&limit=1', token=t, method='GET')[0]
    call('/rest/v1/rpc/create_route', dict(p_name=f"{name.split()[0]}'s loop", p_description='Quiet early in the morning', p_sport=act['sport'], p_public=True, p_activity=act['id'], p_points=None), t)
req = urllib.request.Request(API + '/rest/v1/communities?select=id', json.dumps(dict(name='Nairobi Early Runners', description='We meet before sunrise. All paces.', city='Nairobi', sport='run')).encode(), {'content-type': 'application/json', 'authorization': f'Bearer {t}', 'prefer': 'return=representation'})
c = json.loads(urllib.request.urlopen(req).read())[0]['id']
call('/rest/v1/events', dict(community_id=c, title='Saturday long run', meeting_place='Karura Forest, Gate A', description='10 to 18 km', starts_at=time.strftime('%Y-%m-%dT03:30:00Z', time.gmtime(time.time() + 3 * 86400))), t)
call('/rest/v1/goals', dict(metric='distance', period='month', sport='run', target=60000), T)
print('seeded')
