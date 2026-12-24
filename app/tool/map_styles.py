"""Builds the three map styles in assets/map from OpenFreeMap's Liberty style.

Run from app/: python tool/map_styles.py [liberty.json]
"""
import copy, json, sys, urllib.request
from pathlib import Path

LIBERTY = 'https://tiles.openfreemap.org/styles/liberty'
IMAGERY = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
ELEVATION = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png'

def load():
    if len(sys.argv) > 1: return json.loads(Path(sys.argv[1]).read_text('utf8'))
    req = urllib.request.Request(LIBERTY, headers={'User-Agent': 'map-style-builder'})
    return json.load(urllib.request.urlopen(req, timeout=30))

def street(base):
    """Liberty with darker road edges and buildings, and small roads visible from further out."""
    s = copy.deepcopy(base)
    for l in s['layers']:
        i, p = l['id'], l.setdefault('paint', {})
        if i in ('road_minor_casing', 'bridge_street_casing', 'road_service_track_casing', 'bridge_service_track_casing'):
            p['line-color'] = '#a9a49c'
        elif i in ('road_minor', 'bridge_street'):
            p['line-width'] = ['interpolate', ['exponential', 1.2], ['zoom'], 11.5, 0, 12.5, 1, 14, 3, 20, 18]
        elif i.startswith(('road_', 'bridge_')) and i.endswith('_casing') and p.get('line-color') == '#e9ac77':
            p['line-color'] = '#d98f4e'
        elif i == 'building':
            p['fill-color'] = 'hsl(32,16%,77%)'
            p['fill-outline-color'] = 'hsl(32,12%,58%)'
        elif i == 'building-3d':
            p['fill-extrusion-color'] = 'hsl(32,16%,77%)'
    return s

def terrain(base):
    """An outdoor map: green and tan land, strongly shaded hills, flat brown buildings."""
    s = street(base)
    s['sources']['elevation'] = dict(type='raster-dem', tiles=[ELEVATION], encoding='terrarium', tileSize=256, maxzoom=13)
    s['layers'] = [l for l in s['layers'] if l['id'] not in ('natural_earth', 'building-3d')]
    del s['sources']['ne2_shaded']
    paint = {
        'background': {'background-color': '#dfe5c3'},
        'landuse_residential': {'fill-color': 'rgba(222,207,170,0.75)'},
        'landcover_wood': {'fill-color': '#86b56f', 'fill-opacity': .85},
        'landcover_grass': {'fill-color': '#b5d392', 'fill-opacity': .8},
        'park': {'fill-color': '#a5cc88'},
        'building': {'fill-color': '#b59f80', 'fill-outline-color': '#8d7a5e'},
        'road_minor_casing': {'line-color': '#94866c'},
        'bridge_street_casing': {'line-color': '#94866c'},
        'road_path_pedestrian': {'line-color': '#8a5a2b'},
    }
    for l in s['layers']:
        l['paint'].update(paint.get(l['id'], {}))
        # Without the 3D layer the flat buildings have to stay when zoomed in.
        if l['id'] == 'building': l.pop('maxzoom', None)
    at = next(i for i, l in enumerate(s['layers']) if l['id'] == 'waterway_tunnel')
    # One layer is too faint for gentle slopes. The second, lit from the side, brings them out.
    s['layers'][at:at] = [{'id': f'hills-{light}', 'type': 'hillshade', 'source': 'elevation', 'paint': {
        'hillshade-exaggeration': 1, 'hillshade-illumination-direction': light, 'hillshade-shadow-color': '#4b4a2e',
        'hillshade-highlight-color': '#fffbe6', 'hillshade-accent-color': '#5d6140'}} for light in (335, 290)]
    return s

def satellite(base):
    """Photographs from above, with roads, borders and white labels on top."""
    s = copy.deepcopy(base)
    del s['sources']['ne2_shaded']
    # Rural areas have no photographs closer than level 18, only a "no data" picture.
    s['sources']['imagery'] = dict(type='raster', tiles=[IMAGERY], tileSize=256, maxzoom=18)
    layers = [{'id': 'background', 'type': 'background', 'paint': {'background-color': '#26301f'}},
              {'id': 'imagery', 'type': 'raster', 'source': 'imagery'}]
    for l in s['layers']:
        i, p = l['id'], l.setdefault('paint', {})
        road = l['type'] == 'line' and l.get('source-layer') == 'transportation'
        if road and 'rail' not in i:
            small = any(k in i for k in ('minor', 'street', 'service', 'path'))
            if i.endswith('_casing'):
                p['line-color'] = '#2b2b2b'
                if 'line-opacity' not in p: p['line-opacity'] = .4 if small else .6
            elif small: p['line-opacity'] = .6
            else: p['line-opacity'] = .9
        elif l['type'] == 'symbol':
            if 'text-color' in p: p.update({'text-color': '#ffffff', 'text-halo-color': 'rgba(0,0,0,0.8)', 'text-halo-width': 1.5})
        elif not i.startswith('boundary'): continue
        layers.append(l)
    s['layers'] = layers
    return s

if __name__ == '__main__':
    base, out = load(), Path('assets/map'); out.mkdir(parents=True, exist_ok=True)
    for make in (street, satellite, terrain):
        style = make(base); style['name'] = f'Paceon {make.__name__}'
        (out / f'{make.__name__}.json').write_text(json.dumps(style, separators=(',', ':'), ensure_ascii=False), 'utf8')
