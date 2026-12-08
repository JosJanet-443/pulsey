import json
from pulse.board import MAX_MESSAGE, MAX_TEXT


def test_limits_are_defined():
    assert MAX_MESSAGE >= 1024
    assert MAX_TEXT > 0


def test_json_line_round_trip():
    item = {"type": "snapshot", "text": "hello ♥"}
    encoded = (json.dumps(item, ensure_ascii=False) + "\n").encode()
    decoded = json.loads(encoded.decode().strip())
    assert decoded == item
