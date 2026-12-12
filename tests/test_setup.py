import os

import pytest

from deploy import configure
from deploy.configure import SetupError, claim_owner, write_env


def update(text="/start depo_secret", *, uid=123, chat_type="private", date=100, chat_id=123, bot=False):
    return {
        "update_id": 1,
        "message": {
            "text": text,
            "date": date,
            "from": {"id": uid, "is_bot": bot},
            "chat": {"id": chat_id, "type": chat_type},
        },
    }


def test_fresh_private_challenge_claims_owner():
    assert claim_owner([update()], "depo_secret", 99) == 123


@pytest.mark.parametrize(
    "item",
    [
        update("/start"),
        update("/start wrong"),
        update(chat_type="group"),
        update(date=98),
        update(chat_id=456),
        update(bot=True),
        {"update_id": 1},
    ],
)
def test_other_updates_do_not_claim_owner(item):
    assert claim_owner([item], "depo_secret", 99) is None


def test_setup_writes_restricted_env_without_overwriting_existing_credentials(tmp_path):
    path = tmp_path / ".env"
    path.write_text("BOT_TOKEN=PASTE_TOKEN_HERE\nALLOWED_USER_IDS=\n")
    fake = "123456:" + "x" * 24
    write_env(path, fake, 123)
    assert "ALLOWED_USER_IDS=123\n" in path.read_text()
    assert os.stat(path).st_mode & 0o777 == 0o600
    with pytest.raises(SetupError, match="уже настроен"):
        write_env(path, "999999:" + "y" * 24, 456)
    assert fake in path.read_text()


@pytest.mark.parametrize("token,owner", [("bad", 123), ("123456:" + "x" * 24, 0)])
def test_invalid_credentials_do_not_create_env(tmp_path, token, owner):
    path = tmp_path / ".env"
    with pytest.raises(SetupError):
        write_env(path, token, owner)
    assert not path.exists()


def prepare_terminal(monkeypatch, tmp_path):
    monkeypatch.setattr(configure, "ROOT", tmp_path)
    monkeypatch.setattr(configure.sys.stdin, "isatty", lambda: True)
    monkeypatch.setattr(configure.sys.stdout, "isatty", lambda: True)
    monkeypatch.setattr(configure.getpass, "getpass", lambda prompt: "123456:" + "x" * 24)


def test_wrong_bot_token_rejected_before_claiming(monkeypatch, tmp_path):
    prepare_terminal(monkeypatch, tmp_path)
    methods = []

    def fake_api(token, method, payload=None):
        methods.append(method)
        return {"is_bot": True, "username": "OtherBot"}

    monkeypatch.setattr(configure, "api", fake_api)
    with pytest.raises(SetupError, match="LogicPulseDepoBot"):
        configure.main()
    assert methods == ["getMe"]
    assert not (tmp_path / ".env").exists()


def test_terminal_setup_claims_account_without_printing_token(monkeypatch, tmp_path, capsys):
    prepare_terminal(monkeypatch, tmp_path)
    monkeypatch.setattr(configure.secrets, "token_urlsafe", lambda length: "secret")
    monkeypatch.setattr(configure.time, "time", lambda: 100)

    def fake_api(token, method, payload=None):
        if method == "getMe":
            return {"is_bot": True, "username": "LogicPulseDepoBot"}
        if method == "getWebhookInfo":
            return {"url": ""}
        return [update()]

    monkeypatch.setattr(configure, "api", fake_api)
    configure.main()
    assert "ALLOWED_USER_IDS=123" in (tmp_path / ".env").read_text()
    output = capsys.readouterr().out
    assert "https://t.me/LogicPulseDepoBot?start=depo_secret" in output
    assert "123456:" not in output
