"""Writes the programmes feed's test fixtures from the site's pages saved on 2026-12-09.

Usage: python -I programme_fixtures.py SAVED_PAGES_DIR FIXTURES_DIR SEED_EVENTS_JSON

The saved pages are untrusted downloads: this script only reads them as text.
The kinds below are a reading by hand of the site's 140 announcements; the
platform's rule (src/programmes.ts regularKind) is held to them by the test.
"""
import html
import json
import re
import sys

MONTHLY = {4325, 4276, 3749, 3602, 3416, 2891, 2831, 2568, 2458, 2433, 2298, 1886, 1819, 1753, 1734, 1624, 1569,
           1556, 1490, 1406, 1015, 957, 851, 671, 560, 516, 473, 405, 406, 313, 220}
SALANA = {4190, 3342, 2252, 2013, 775, 743, 387, 345}
AITEKAAF = {715, 326}

LINK = re.compile(r'data-linktype="event-title" data-title="([^"]*)" data-id="(\d+)" href="([^"]+)"')
DAY = re.compile(r'(\d{2}-[A-Za-z]{3}-\d{4})')
PICTURE = re.compile(r'data:image/[a-z+.-]+;base64,[A-Za-z0-9+/=]+')


def text(path):
    with open(path, encoding='utf-8', newline='') as handle:
        return handle.read()


def write(path, value):
    with open(path, 'w', encoding='utf-8', newline='') as handle:
        handle.write(value)


def main(saved, fixtures, seed):
    for source, name in (('seminars.html', 'programmes-seminars-1.html'),
                         ('announcements.html', 'programmes-announcements-1.html'),
                         ('s4319.html', 'programmes-seminar-4319.html'),
                         ('s4283.html', 'programmes-seminar-4283.html'),
                         ('a4325.html', 'programmes-announcement-4325.html')):
        write(fixtures + '/' + name, text(saved + '/' + source))
    # The home page with its pictures' bytes cut out (1.4 MB of them); nothing else is changed.
    write(fixtures + '/programmes-home.html', PICTURE.sub('data:image/png;base64,', text(saved + '/home.html')))

    rows = []
    for page in ['announcements.html'] + ['ann-%d.html' % number for number in range(2, 15)]:
        raw = text(saved + '/' + page)
        for found in LINK.finditer(raw):
            number = int(found.group(2))
            day = DAY.search(raw[found.end():found.end() + 1500])
            kind = ('monthlyIjtema' if number in MONTHLY else 'salanaIjtema' if number in SALANA
                    else 'ramadanAitekaaf' if number in AITEKAAF else None)
            rows.append({'number': str(number), 'name': found.group(3).rsplit('/', 1)[-1][:-5],
                         'day': day.group(1) if day else None,
                         'titleUrdu': ' '.join(html.unescape(found.group(1)).split()), 'kind': kind})
    assert len(rows) == 140, len(rows)
    assert sum(1 for row in rows if row['kind']) == len(MONTHLY) + len(SALANA) + len(AITEKAAF)
    # The seed's rows for the seminars of the saved first page, as the seed holds them.
    listed = {found.group(2) for found in LINK.finditer(text(saved + '/seminars.html'))}
    with open(seed, encoding='utf-8') as handle:
        events = json.load(handle)
    held = [row for row in events
            if (re.search(r'/seminar/(\d+)/', row.get('sourceUrl') or '') or [None, None])[1] in listed]
    write(fixtures + '/programmes-announcements.json',
          json.dumps({'announcements': rows, 'seed': held}, ensure_ascii=False, indent=1) + '\n')
    print(len(rows), 'announcements;', sum(1 for row in rows if row['kind']), 'of them notices of a regular programme;',
          len(held), 'of the', len(listed), 'seminars of the saved page are in the seed')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3])
