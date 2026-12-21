"""Genera el piso de demostración: un edificio FICTICIO, sin relación con ninguno real.

Escribe, con la escala del proyecto (100 px = 1 m, ver docs/map-format.md):
- assets/maps/piso_demo.svg
- assets/data/recintos/piso_demo.json
- assets/data/entornos/demo/{grafo,beacon_config}.json y su copia activa

Uso, desde la raíz del repo:  py tools/piso_demo.py
"""
import json
import math
from pathlib import Path

ANCHO, ALTO, PISO = 92.0, 54.0, 1
UUID = '12345678-1234-1234-1234-123456789abc'
PUERTA = 1.1

# id, código, nombre, tipo, etiqueta corta, (x0, y0, x1, y1), lado y posición de la puerta
R = [
    ('esc_a', None, 'Escalera A', 'ESCALERA', 'Escalera', (2, 2, 10, 11), 's', 8.5),
    ('r101', '1-101', 'Aula 1-101', 'SALON', '1-101', (10, 2, 20, 11), 's', 12),
    ('r102', '1-102', 'Aula 1-102', 'SALON', '1-102', (20, 2, 30, 11), 's', 22),
    ('r103', '1-103', 'Lab. de Química', 'SALON', '1-103', (30, 2, 40, 11), 's', 32),
    ('r104', '1-104', 'Lab. de Física', 'SALON', '1-104', (40, 2, 52, 11), 's', 50),
    ('r105', '1-105', 'Aula 1-105', 'SALON', '1-105', (52, 2, 62, 11), 's', 54),
    ('r106', '1-106', 'Aula 1-106', 'SALON', '1-106', (62, 2, 72, 11), 's', 64),
    ('r107', '1-107', 'Taller de Diseño', 'SALON', '1-107', (72, 2, 82, 11), 's', 74),
    ('bano_a', None, 'Baño de damas', 'BANO', 'Damas', (82, 2, 90, 6.5), 'o', 4.2),
    ('bano_b', None, 'Baño de caballeros', 'BANO', 'Caballeros', (82, 6.5, 90, 11), 's', 84),
    ('of_1', None, 'Orientación estudiantil', 'OFICINA', 'Oficina', (2, 14.5, 11, 22.5), 'e', 16.5),
    ('of_2', None, 'Sala de profesores', 'OFICINA', 'Oficina', (2, 22.5, 11, 31), 'e', 24.5),
    ('r108', '1-108', 'Sala de Música', 'SALON', '1-108', (2, 31, 11, 39.5), 'e', 33),
    ('patio', None, 'Patio central', 'BALCON', 'Patio', (14.5, 14.5, 34, 39.5), 'n', 24),
    ('r109', '1-109', 'Biblioteca', 'SALON', '1-109', (34, 14.5, 44, 27), 'e', 20),
    ('r110', '1-110', 'Sala de Estudio', 'SALON', '1-110', (34, 27, 44, 39.5), 'e', 34),
    ('asc', None, 'Ascensor', 'ASCENSOR', 'Ascensor', (48, 33, 51.5, 36.5), 'o', 34.75),
    ('bodega', None, 'Depósito', 'SERVICIO', None, (48, 36.5, 51.5, 39.5), 's', 49.8),
    ('bano_c', None, 'Baño familiar', 'BANO', 'Baño', (48, 14.5, 54, 20), 'o', 17),
    ('of_3', None, 'Enfermería', 'OFICINA', 'Oficina', (48, 20, 54, 27), 'o', 21.5),
    ('r111', '1-111', 'Auditorio', 'SALON', '1-111', (54, 14.5, 77.5, 27), 'n', 66),
    ('r112', '1-112', 'Lab. de Cómputo', 'SALON', '1-112', (51.5, 27, 64.5, 39.5), 's', 58),
    ('r113', '1-113', 'Lab. de Robótica', 'SALON', '1-113', (64.5, 27, 77.5, 39.5), 's', 71),
    ('of_4', None, 'Coordinación', 'OFICINA', 'Oficina', (81, 14.5, 90, 22.5), 'o', 16.5),
    ('of_5', None, 'Secretaría', 'OFICINA', 'Oficina', (81, 22.5, 90, 31), 'o', 24.5),
    ('of_6', None, 'Dirección', 'OFICINA', 'Oficina', (81, 31, 90, 39.5), 'o', 33),
    ('r114', '1-114', 'Aula 1-114', 'SALON', '1-114', (2, 43, 12, 52), 'n', 10),
    ('r115', '1-115', 'Aula 1-115', 'SALON', '1-115', (12, 43, 22, 52), 'n', 20),
    ('r116', '1-116', 'Aula 1-116', 'SALON', '1-116', (22, 43, 32, 52), 'n', 30),
    ('of_7', None, 'Bienestar estudiantil', 'OFICINA', 'Oficina', (32, 43, 40, 52), 'n', 38),
    ('of_8', None, 'Recepción', 'OFICINA', 'Oficina', (52, 43, 60, 52), 'n', 54),
    ('r117', '1-117', 'Aula 1-117', 'SALON', '1-117', (60, 43, 70, 52), 'n', 62),
    ('r118', '1-118', 'Aula 1-118', 'SALON', '1-118', (70, 43, 82, 52), 'n', 72),
    ('esc_b', None, 'Escalera B', 'ESCALERA', 'Escalera', (82, 43, 90, 52), 'n', 84),
]
CIRCULACION = [(2, 11, 90, 14.5), (2, 39.5, 90, 43), (11, 14.5, 14.5, 39.5),
               (77.5, 14.5, 81, 39.5), (44, 14.5, 48, 39.5), (40, 43, 52, 52),
               (48, 27, 51.5, 33)]
EJES = {
    'norte': ('Pasillo norte', (4, 12.75), (88, 12.75)),
    'sur': ('Pasillo sur', (4, 41.25), (88, 41.25)),
    'oeste': ('Pasillo oeste', (12.75, 12.75), (12.75, 41.25)),
    'este': ('Pasillo este', (79.25, 12.75), (79.25, 41.25)),
    'central': ('Pasillo central', (46, 12.75), (46, 41.25)),
}
# Tres escalones en el pasillo central: la ruta accesible tiene que rodear.
ESCALONES = (29.0, 31.0)
VENTANAS_X = [(v, 2.0) for v in range(11, 80, 10)] + [(v, 52.0) for v in range(3, 32, 10)] + [(61, 52.0), (71, 52.0)]


def rect(x0, y0, x1, y1, m=0.0):
    return [[x0 + m, y0 + m], [x1 - m, y0 + m], [x1 - m, y1 - m], [x0 + m, y1 - m]]


def en_puerta(caja, lado, pos, fuera):
    x0, y0, x1, y1 = caja
    return {'n': (pos, y0 - fuera), 's': (pos, y1 + fuera),
            'o': (x0 - fuera, pos), 'e': (x1 + fuera, pos)}[lado]


def muros():
    """Bordes de los recintos y de la fachada, unidos por recta y sin los vanos de puerta."""
    rectas = {}
    def pon(eje, c, a, b):
        rectas.setdefault((eje, c), []).append((min(a, b), max(a, b)))
    for *_, (x0, y0, x1, y1), _l, _p in R:
        pon('h', y0, x0, x1); pon('h', y1, x0, x1); pon('v', x0, y0, y1); pon('v', x1, y0, y1)
    for x in (2, 90):
        pon('v', x, 11, 14.5); pon('v', x, 39.5, 43)
    pon('h', 52, 40, 52)
    huecos = [(('h' if l in 'ns' else 'v'),
               {'n': c[1], 's': c[3], 'o': c[0], 'e': c[2]}[l], p - PUERTA / 2, p + PUERTA / 2)
              for *_, c, l, p in R] + [('h', 52, 44.6, 47.4)]
    out = []
    for (eje, c), tramos in rectas.items():
        unidos = []
        for a, b in sorted(tramos):
            if unidos and a <= unidos[-1][1]:
                unidos[-1][1] = max(unidos[-1][1], b)
            else:
                unidos.append([a, b])
        for a, b in unidos:
            for e, k, h0, h1 in sorted(huecos, key=lambda h: h[2]):
                if e == eje and k == c and a < h0 and h1 < b:
                    out.append((eje, c, a, h0)); a = h1
            out.append((eje, c, a, b))
    return out


def px(v):
    return f'{v * 100:g}'


def svg():
    linea = lambda e, c, a, b: (f'M{px(a)} {px(c)}L{px(b)} {px(c)}' if e == 'h'
                                else f'M{px(c)} {px(a)}L{px(c)} {px(b)}')
    d_muros = ''.join(linea(*m) for m in muros())
    puertas = ''
    for *_, c, lado, p in R:
        x, y = en_puerta(c, lado, p, 0)
        a = PUERTA / 2
        dentro = {'n': (0, 1), 's': (0, -1), 'o': (1, 0), 'e': (-1, 0)}[lado]
        ix, iy = (x - a, y) if lado in 'ns' else (x, y - a)
        fx, fy = (x + a, y) if lado in 'ns' else (x, y + a)
        hx, hy = ix + dentro[0] * PUERTA, iy + dentro[1] * PUERTA
        giro = {'n': 0, 's': 1, 'o': 1, 'e': 0}[lado]
        puertas += f'M{px(ix)} {px(iy)}L{px(hx)} {px(hy)}A{px(PUERTA)} {px(PUERTA)} 0 0 {giro} {px(fx)} {px(fy)}'
    det = ''
    for y in (ESCALONES[0] + .4, ESCALONES[0] + 1, ESCALONES[0] + 1.6):
        det += f'M4400 {px(y)}L4800 {px(y)}'
    for x0, y0 in ((2, 2), (82, 43)):
        for i in range(9):
            det += f'M{px(x0 + 1)} {px(y0 + 1.6 + i * .7)}L{px(x0 + 7)} {px(y0 + 1.6 + i * .7)}'
        det += f'M{px(x0 + 4)} {px(y0 + 1.6)}L{px(x0 + 4)} {px(y0 + 7.2)}'
    vent = ''.join(f'M{px(x)} {px(y - .12)}L{px(x + 8)} {px(y - .12)}M{px(x)} {px(y + .12)}L{px(x + 8)} {px(y + .12)}'
                   for x, y in VENTANAS_X)
    w, h = px(ANCHO), px(ALTO)
    base = 'fill="none" stroke="currentColor" stroke-linecap="square"'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">\n'
            '<!-- Piso FICTICIO de demostración, generado por tools/piso_demo.py. 100 px = 1 m. -->\n'
            f'<path id="ventanas" {base} stroke-opacity="0.35" stroke-width="4" d="{vent}"/>\n'
            f'<path id="detalles" {base} stroke-opacity="0.35" stroke-width="5" d="{det}"/>\n'
            f'<path id="puertas" {base} stroke-opacity="0.5" stroke-width="5" d="{puertas}"/>\n'
            f'<path id="muros" {base} stroke-width="20" d="{d_muros}"/>\n</svg>\n')


def grafo():
    nodos, aristas, ids = [], [], {}
    cortes = {k: [a, b] for k, (_, a, b) in EJES.items()}
    def nodo(p, nombre):
        p = (round(p[0], 2), round(p[1], 2))
        if p not in ids:
            ids[p] = f'c_{len(ids) + 1:02d}'
            nodos.append(dict(id=ids[p], nombre=nombre, tipo='INTERSECCION', x=p[0], y=p[1], piso=PISO, accesible=True))
        return ids[p]
    def arista(o, d, p, q, paso=True):
        aristas.append(dict(origenId=o, destinoId=d, distancia=round(math.dist(p, q), 2),
                            tipoObstaculo='NINGUNO' if paso else 'ESCALERA', accesible=paso))
    for x in (12.75, 46, 79.25):
        cortes['norte'].append((x, 12.75)); cortes['sur'].append((x, 41.25))
    cortes['central'] += [(46, ESCALONES[0]), (46, ESCALONES[1])]
    enlaces = []
    for i, cod, nombre, tipo, _c, caja, lado, pos in R:
        if tipo in ('SERVICIO', 'BALCON'):
            continue
        p = en_puerta(caja, lado, pos, .3)
        if i == 'bano_a':          # su puerta da al pasillo norte por el lateral
            p = (81.7, 11.3)
        def pie(k):
            _, a, b = EJES[k]
            return (min(max(p[0], a[0]), b[0]), min(max(p[1], a[1]), b[1]))
        eje = min(EJES, key=lambda k: math.dist(p, pie(k)))
        q = tuple(round(v, 2) for v in pie(eje)); cortes[eje].append(q); enlaces.append((i, cod, nombre, tipo, p, q))
    for k, (nombre, a, b) in EJES.items():
        pts = sorted(set(cortes[k]))
        for p, q in zip(pts, pts[1:]):
            escalon = k == 'central' and p[1] == ESCALONES[0] and q[1] == ESCALONES[1]
            arista(nodo(p, nombre), nodo(q, nombre), p, q, not escalon)
    ent = (46.0, 50.5)
    nodos.insert(0, dict(id='entrada_principal', nombre='Entrada principal', tipo='ENTRADA', x=ent[0], y=ent[1], piso=PISO, accesible=True))
    arista('entrada_principal', ids[(46, 41.25)], ent, (46, 41.25))
    for i, cod, nombre, tipo, p, q in enlaces:
        nodos.append(dict(id=f'p_{i}', nombre=nombre if not cod or cod in nombre else f'{nombre} ({cod})', tipo=tipo,
                          x=round(p[0], 2), y=round(p[1], 2), piso=PISO, accesible=tipo != 'ESCALERA'))
        arista(f'p_{i}', ids[q], p, q)
    return dict(version='1.0', piso=PISO, edificio='Demo', origen_descripcion='Esquina superior izquierda del plano, en metros',
                mapa_svg='assets/maps/piso_demo.svg', recintos_json='assets/data/recintos/piso_demo.json',
                mapa_ancho_metros=ANCHO, mapa_alto_metros=ALTO,
                _nota='Piso FICTICIO de demostración, generado por tools/piso_demo.py.', nodos=nodos, aristas=aristas)


def main():
    recintos = [dict(id=i, codigo=cod, nombre=n, nombre_oficial=n, tipo=t, etiqueta_corta=c,
                     area_m2=round((b[2] - b[0]) * (b[3] - b[1]), 1), etiqueta=[(b[0] + b[2]) / 2, (b[1] + b[3]) / 2],
                     poligono=rect(*b, .08), nodo_id=None if t in ('SERVICIO', 'BALCON') else f'p_{i}')
                for i, cod, n, t, c, b, *_ in R]
    plano = dict(version='1.0', fuente='Piso ficticio de demostración', generado_por='tools/piso_demo.py',
                 mapa_ancho_metros=ANCHO, mapa_alto_metros=ALTO,
                 circulacion=[rect(*c) for c in CIRCULACION], recintos=recintos)
    sitios = [(5, 11.15), (27, 14.35), (46, 11.15), (66, 11.15), (86, 14.35), (14.35, 27), (77.65, 27),
              (44.15, 24), (6, 42.85), (27, 39.65), (57, 42.85), (86, 39.65)]
    config = dict(_descripcion='Balizas FICTICIAS del piso de demostración. Con balizas reales, cambia el UUID y las posiciones (docs/setup-beacons.md).',
                  uuid=UUID, major=PISO,
                  calibracion=dict(txPower_dbm_default=-59, n_exponente_perdida=1.6, ventana_media_movil=8,
                                   tolerancia_snap_metros=3.0, expiracion_lectura_segundos=3, snap_por_defecto=False),
                  beacons=[dict(minor=k + 1, x=x, y=y, descripcion=f'Baliza de ejemplo {k + 1}') for k, (x, y) in enumerate(sitios)])
    def esc(ruta, texto):
        Path(ruta).parent.mkdir(parents=True, exist_ok=True); Path(ruta).write_text(texto, encoding='utf-8', newline='\n')
    js = lambda o, i=2: json.dumps(o, ensure_ascii=False, indent=i) + '\n'
    esc('assets/maps/piso_demo.svg', svg())
    esc('assets/data/recintos/piso_demo.json', js(plano, 1))
    for d in ('assets/data/entornos/demo/', 'assets/data/'):
        esc(d + 'grafo.json', js(grafo())); esc(d + 'beacon_config.json', js(config))
    print(len(recintos), 'recintos')


if __name__ == '__main__':
    main()
