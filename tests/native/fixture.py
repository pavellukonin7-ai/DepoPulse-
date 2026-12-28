"""Synthetic import fixtures for disposable native acceptance devices only."""
import datetime
import json
import pathlib
import sys


def make():
    now = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=3)
    previous = now.replace(day=1) - datetime.timedelta(days=1)
    month = previous.strftime('%Y-%m')
    return {
        'format': 'depopulse', 'version': 2, 'offset': 3,
        'profiles': {month: {'depot': 'Synthetic depot', 'role': 'Driver',
                             'rate': '420.50', 'norm': '168'}},
        'entries': [{'id': 'native-fixture', 'kind': 'Imported shift',
                     'start': f'{month}-15T08:00:00', 'end': f'{month}-15T20:00:00',
                     'breaks': [[f'{month}-15T12:00:00', f'{month}-15T12:30:00'],
                                [f'{month}-15T16:00:00', f'{month}-15T16:15:00']],
                     'planned': False, 'color': 1, 'note': 'Synthetic native import'}],
        'marks': {},
    }


if __name__ == '__main__':
    destination = pathlib.Path(sys.argv[1])
    destination.mkdir(parents=True, exist_ok=True)
    (destination / 'fixture.json').write_text(json.dumps(make(), ensure_ascii=False))
