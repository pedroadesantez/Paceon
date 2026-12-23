"""Drives the installed debug app on an Android emulator through adb.

    python tool/device.py journey      sign-up to a saved, uploaded activity
    python tool/device.py offline      record with no network, kill the app, recover, sync
    python tool/device.py shot NAME    save a screenshot

Needs: one running emulator, the debug app installed, and supabase/local running.
"""
import math, os, re, subprocess, sys, threading, time
from pathlib import Path

SDK = Path(os.environ.get('ANDROID_HOME') or Path(os.environ['LOCALAPPDATA']) / 'Android/Sdk')
ADB = str(SDK / 'platform-tools/adb'); PKG = 'app.paceon'
OUT = Path(os.environ.get('SHOTS', 'build/shots')); OUT.mkdir(parents=True, exist_ok=True); sys.stdout.reconfigure(encoding='utf8')
START = (-1.2921, 36.8219)

def adb(*a, check=True, raw=False):
    r = subprocess.run([ADB, *a], capture_output=True, timeout=60)
    if check and r.returncode: raise RuntimeError(f'adb {a}: {r.stderr.decode()[:300]}')
    return r.stdout if raw else r.stdout.decode('utf8', 'replace')
def sh(c, **k): return adb('shell', c, **k)
def shot(name): (OUT / f'{name}.png').write_bytes(adb('exec-out', 'screencap', '-p', raw=True)); print('shot', name)

def nodes():
    x = sh('rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; cat /sdcard/ui.xml', check=False)
    out = []
    for m in re.finditer(r'<node ([^>]*)', x):
        a = dict(re.findall(r'([\w-]+)="([^"]*)"', m[1])); b = list(map(int, re.findall(r'\d+', a.get('bounds', '')))) or [0] * 4
        out.append(dict(text=' '.join(filter(None, [a.get('text'), a.get('content-desc'), a.get('hint')])).replace('&#10;', ' | ').replace('&amp;', '&'), cls=a.get('class', ''), b=b, clickable=a.get('clickable') == 'true'))
    return out
def screen(): return ' ¦ '.join(n['text'] for n in nodes() if n['text'])
def find(label, exact=False, timeout=25):
    end = time.time() + timeout
    while True:
        ns = nodes()
        for test in (lambda t: t == label, lambda t: not exact and t.startswith(label), lambda t: not exact and label in t):
            hit = [n for n in ns if test(n['text']) and n['b'][3] > n['b'][1]]
            if hit: return hit[-1]
        if time.time() > end:
            shot('FAILED'); raise AssertionError(f'"{label}" not on screen. Seen: {" ¦ ".join(n["text"] for n in ns if n["text"])[:900]}')
        time.sleep(.5)
def tap(label, **k):
    b = find(label, **k)['b']; sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}'); time.sleep(.8)
def fields(): return [n for n in nodes() if 'EditText' in n['cls']]
def wait_fields(n):  # Flutter does not expose field labels to uiautomator
    for _ in range(50):
        if len(fields()) >= n: return
        time.sleep(.5)
    shot('FAILED'); raise AssertionError(f'{n} fields not on screen: {screen()[:600]}')
def fill(i, value):
    b = fields()[i]['b']; sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}'); time.sleep(.5)
    sh("input text '%s'" % value.replace(' ', '%s')); time.sleep(.4)
def hide_keyboard():
    if 'mInputShown=true' in sh('dumpsys input_method'): sh('input keyevent 4'); time.sleep(.6)

class Walk:
    """Feeds the emulator's GPS chip a position each second, heading east."""
    def __init__(self, speed=3.0): self.speed, self.m, self.on, self.feed = speed, 0.0, True, True; threading.Thread(target=self.run, daemon=True).start()
    def run(self):
        t = time.time()
        while self.on:
            now = time.time(); self.m += (now - t) * self.speed; t = now
            if self.feed:
                lng = START[1] + self.m / (111195 * math.cos(math.radians(START[0])))
                subprocess.run([ADB, 'emu', 'geo', 'fix', f'{lng:.7f}', str(START[0]), '1650', '9', f'{self.speed*1.94384:.2f}'], capture_output=True)
            time.sleep(max(0, 1 - (time.time() - now)))

def launch():
    sh(f'monkey -p {PKG} -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1')
def distance():
    for _ in range(20):
        for n in nodes():
            m = re.match(r'([\d.]+) km(?!/)', n['text'])
            if m: return float(m[1])
        time.sleep(.5)
    raise AssertionError('no distance on screen')
def fresh_start():
    sh(f'pm clear {PKG}')
    for p in ('ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION', 'POST_NOTIFICATIONS'): sh(f'pm grant {PKG} android.permission.{p}')
    sh('settings put global window_animation_scale 0; settings put global transition_animation_scale 0'); launch()

def sign_up():
    name = f'dev{int(time.time()) % 1000000}'
    find('Create account', timeout=60); shot('01-welcome'); tap('Create account')
    wait_fields(2); fill(0, f'{name}@example.com'); fill(1, 'passw0rd1'); hide_keyboard(); shot('02-sign-up'); tap('Create account')
    find('Confirm'); wait_fields(1); shot('03-code'); fill(0, '123456'); hide_keyboard()
    if any(n['text'] == 'Confirm' for n in nodes()): tap('Confirm')
    find('What do you do?', timeout=30); wait_fields(2); fill(0, 'Amani'); fill(1, name); hide_keyboard(); shot('04-create-profile')
    for _ in range(4):
        if any('Start using Paceon' in n['text'] for n in nodes()): break
        sh('input swipe 500 1700 500 700 200'); time.sleep(.6)
    tap('Start using Paceon'); find('Record an activity'); shot('05-home-empty'); return name

def journey():
    fresh_start(); name = sign_up(); w = Walk()
    tap('Record an activity'); find('Start', timeout=40); time.sleep(3); shot('06-ready'); tap('Start', exact=True)
    time.sleep(25); a = distance(); shot('07-recording'); assert a > .03, a
    m0 = w.m; sh('input keyevent 26'); time.sleep(30); sh('input keyevent 224; wm dismiss-keyguard'); time.sleep(2)
    b = distance(); print(f'screen off: moved {(w.m-m0)/1000:.3f} km, recorded {b-a:.3f} km'); assert b - a > .06, (a, b)
    tap('Pause'); time.sleep(2); c = distance(); time.sleep(8); assert distance() == c, 'distance grew while paused'; shot('08-paused')
    tap('Resume'); time.sleep(12); d = distance(); assert 0 < d - c < .06, (c, d)
    tap('Pause'); tap('Finish'); find('Save activity'); shot('09-save')
    tap('Everyone') if any(n['text'] == 'Everyone' for n in nodes()) else None
    for _ in range(4):
        if any(n['text'] == 'Save activity' and n['b'][1] > 400 for n in nodes()): break
        sh('input swipe 500 1700 500 700 200'); time.sleep(.6)
    tap('Save activity', exact=True); time.sleep(5); shot('10-saved'); w.on = False; print('user', name, 'distance', d); print(screen()[:600])

def scroll_to(label, prefix=False):
    for _ in range(12):
        hit = [n for n in nodes() if (n['text'].startswith(label) if prefix else n['text'] == label) and n['b'][3] > n['b'][1] and n['b'][1] > 300]
        if hit: return
        sh('input swipe 500 1700 500 900 250'); time.sleep(.7)
    shot('FAILED'); raise AssertionError(f'{label} not found: {screen()[:500]}')

def network(on):
    v = 'enable' if on else 'disable'; sh(f'svc wifi {v}; svc data {v}'); time.sleep(3)

def offline():
    """Continues from journey(): signed in, on the home screen."""
    w = Walk(); network(False)
    try:
        launch(); tap('Record an activity'); find('Start', timeout=40); time.sleep(3); tap('Start', exact=True); time.sleep(20); a = distance(); shot('11-offline')
        sh(f'am force-stop {PKG}'); print('killed at', a); time.sleep(5); launch(); find('Resume', timeout=60); time.sleep(1); b = distance(); shot('12-recovery')
        assert b >= a, (a, b)
        finish_offline(b)
    finally: network(True); w.on = False

def finish_offline(recorded):
    tap('Finish', exact=True); find('Save activity'); scroll_to('Save activity'); sh('input swipe 500 1700 500 700 200'); time.sleep(.6)
    tap('Save activity'); time.sleep(4); shot('13-saved-offline'); print('offline:', screen()[:400])
    network(True); print('network back'); launch(); time.sleep(45); shot('14-synced'); print('online:', screen()[:500])

def back(): sh('input keyevent 4'); time.sleep(1.2)
def down(): sh('input swipe 540 1700 540 600 300'); time.sleep(1.5)

def tour(prefix=''):
    """Opens the main screens and saves a picture of each. Run tool/seed.py first."""
    s = lambda n: shot(f'{prefix}{n}')
    sh(f'am force-stop {PKG}'); launch(); find('Home', timeout=60); time.sleep(5); s('t01-home')
    tap('Karura before work') if 'Karura before work' in screen() else tap('Avg pace'); time.sleep(7); s('t02-activity'); down(); s('t03-activity-2'); down(); s('t04-activity-3'); back()
    tap('Explore', exact=True); time.sleep(4); s('t05-explore')
    for i, t in enumerate(('Athletes', 'Routes', 'Communities', 'Events')): tap(t); time.sleep(3); s(f't0{6+i}-{t.lower()}')
    tap('Progress', exact=True); time.sleep(5); s('t10-progress'); down(); s('t11-progress-2'); down(); s('t12-progress-3')
    tap('Profile', exact=True); time.sleep(4); s('t13-profile')
    tap('Home', exact=True); tap('Challenges'); time.sleep(3); s('t14-challenges'); back()
    tap('Messages'); time.sleep(3); s('t15-messages'); back()

def tour_more():
    """The remaining screens, in dark mode."""
    sh('cmd uimode night yes'); sh(f'am force-stop {PKG}'); launch(); find('Karura', timeout=60); time.sleep(2); shot('u01-home')
    tap('Notifications'); time.sleep(3); shot('u02-notifications'); back()
    tap('Progress', exact=True); time.sleep(4); tap('Run', exact=True); time.sleep(3); down(); shot('u03-progress-run')
    tap('Explore', exact=True); tap('Athletes'); time.sleep(2); tap('Leila Hassan'); time.sleep(3); shot('u04-athlete'); back()
    tap('Routes'); time.sleep(3); tap("Leila's loop"); time.sleep(7); shot('u05-route'); back()
    tap('Communities'); time.sleep(3); tap('Nairobi Early Runners'); time.sleep(3); shot('u06-community'); back()
    tap('Challenges'); time.sleep(3); tap('Monthly 100K'); time.sleep(3); tap('Join'); time.sleep(3); shot('u07-challenge'); back(); tap('Leaderboard'); time.sleep(3); shot('u08-leaderboard'); back(); back()
    tap('Profile', exact=True); time.sleep(2); tap('Activity history'); time.sleep(3); shot('u09-history'); back()
    tap('Settings'); time.sleep(2); shot('u10-settings'); tap('Privacy and location'); time.sleep(2); shot('u11-privacy'); back(); back()
    sh('cmd uimode night no')

def social():
    """Continues from journey() and tool/seed.py: follow, kudos, comment, settings, sign out and in, delete the account."""
    email = sys.argv[2]; sh(f'am force-stop {PKG}'); launch(); find('Home', timeout=60); time.sleep(4)
    scroll_to('Give kudos', prefix=True); tap('Give kudos'); find('Remove kudos'); print('ok kudos')
    tap('Karura before work') if 'Karura before work' in screen() else tap('Avg pace'); time.sleep(5)
    fill(0, 'Nice one'); hide_keyboard(); tap('Post comment'); find('Nice one'); time.sleep(2); shot('s01-comment'); print('ok comment'); back()
    tap('Explore', exact=True); tap('Communities'); tap('Nairobi Early Runners'); tap('Join community'); find('Leave community'); print('ok join community'); back()
    tap('Profile', exact=True); tap('Settings'); tap('Miles'); time.sleep(2); back(); find(' mi'); print('ok miles'); tap('Settings'); tap('Kilometres'); time.sleep(2)
    scroll_to('Sign out'); tap('Sign out', exact=True); time.sleep(1); shot('s02-sign-out'); b = [n for n in nodes() if n['text'] == 'Sign out'][-1]['b']; sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}')
    find('Create account'); print('ok signed out'); tap('Sign in', exact=True); wait_fields(2); fill(0, email); fill(1, 'wrongpass1'); hide_keyboard(); tap([n for n in nodes() if n['text'] == 'Sign in'][-1]['text']); find('do not match'); print('ok wrong password refused')
    b = fields()[1]['b']; sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}'); sh('input keyevent 123 ' + '67 ' * 12); sh('input text passw0rd1'); hide_keyboard(); tap('Sign in', exact=True); find('Record an activity', timeout=30); print('ok signed in')
    tap('Profile', exact=True); tap('Settings'); scroll_to('Delete account'); tap('Delete account'); wait_fields(1); fill(0, 'passw0rd1'); hide_keyboard(); shot('s03-delete'); tap('Delete account', exact=True); time.sleep(1.5)
    b = [n for n in nodes() if n['text'] == 'Delete account'][-1]['b']; sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}'); find('Create account', timeout=30); print('ok account deleted')
    tap('Sign in', exact=True); wait_fields(2); fill(0, email); fill(1, 'passw0rd1'); hide_keyboard(); tap('Sign in', exact=True); find('do not match'); print('ok deleted account cannot sign in')

if __name__ == '__main__':
    {'journey': journey, 'offline': offline, 'shot': lambda: shot(sys.argv[2]), 'more': tour_more, 'social': social, 'tour': lambda: tour(*sys.argv[2:]), 'finish': lambda: finish_offline(0), 'screen': lambda: print(screen())}[sys.argv[1]]()
