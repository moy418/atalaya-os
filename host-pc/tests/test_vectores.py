"""The shared protocol vectors (tests/vectores/protocolo-v1.json) — the same file the Swift and Java tests check."""
import json
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey

from atalaya_host import crypto, household
from atalaya_host import protocol as P
from atalaya_host.audio import AudioPacket
from atalaya_host.video import VideoPacket

V = json.loads((Path(__file__).parent / "vectores/protocolo-v1.json").read_text("utf-8"))
X = bytes.fromhex
RAW = serialization.Encoding.Raw


def pub(k):
    return k.public_key().public_bytes(RAW, serialization.PublicFormat.Raw)


def test_message_types_and_frame():
    assert {t.name: int(t) for t in P.MessageType} == V["tipos"]
    m = V["marco"]
    assert P.encode_frame(m["tipo"], X(m["carga_hex"])).hex() == m["bytes_hex"]
    assert list(P.FrameParser().feed(X(m["bytes_hex"]))) == [(m["tipo"], X(m["carga_hex"]))]


def test_handshake_keys_and_signature():
    s, k = V["saludo"], V["saludo"]["privadas_de_prueba"]
    c_eph = X25519PrivateKey.from_private_bytes(X(k["efimera_visor"]))
    s_eph = X25519PrivateKey.from_private_bytes(X(k["efimera_host"]))
    c_id = Ed25519PrivateKey.from_private_bytes(X(k["identidad_visor"]))
    s_id = Ed25519PrivateKey.from_private_bytes(X(k["identidad_host"]))
    assert [pub(c_eph).hex(), pub(s_eph).hex(), pub(c_id).hex(), pub(s_id).hex()] == [
        s["efimera_visor_pub"], s["efimera_host_pub"], s["identidad_visor_pub"], s["identidad_host_pub"]]
    tr = crypto.transcript(pub(c_eph), pub(s_eph), pub(c_id), pub(s_id))
    assert tr.hex() == s["transcript"]
    shared = c_eph.exchange(s_eph.public_key())
    assert shared.hex() == s["secreto_x25519"] == s_eph.exchange(c_eph.public_key()).hex()
    assert crypto.Identity.verify(X(s["firma_host_del_transcript"]), tr, pub(s_id))
    c2s, s2c = crypto.derive_keys(shared, tr, None)
    assert (c2s.hex(), s2c.hex()) == (s["llave_c2s"], s["llave_s2c"])
    c2s, s2c = crypto.derive_keys(shared, tr, "123456")
    assert (c2s.hex(), s2c.hex()) == (s["con_codigo_123456"]["llave_c2s"], s["con_codigo_123456"]["llave_s2c"])


def test_sealed_messages_both_directions():
    s = V["saludo"]
    viewer = crypto.SecureChannel(send_key=X(s["llave_c2s"]), receive_key=X(s["llave_s2c"]))
    host = crypto.SecureChannel(send_key=X(s["llave_s2c"]), receive_key=X(s["llave_c2s"]))
    for m in V["cifrado"]["mensajes"]:
        sealed = viewer.seal(m["tipo"], m["claro"].encode())
        assert sealed.hex() == m["sellado_hex"]
        assert host.open(m["tipo"], sealed).decode() == m["claro"]


def test_json_shapes():
    h = P.Hello.decode(json.dumps(V["hello_json"]).encode())
    assert (h.device_name, h.kind(), h.audio_codecs, h.codecs) == ("Prueba", "tablet", ["opus"], ["h264", "hevc"])
    assert json.loads(h.encode()) == V["hello_json"]
    for name, obj in V["input_json"].items():
        e = P.decode_input(json.dumps(obj).encode())
        assert e.kind == name and json.loads(P.encode_input(e)) == obj


def test_video_and_audio_packets():
    v = V["video_packet"]
    vp = VideoPacket(v["keyframe"], v["pts_micros"], [X(p) for p in v["parametros_hex"]], X(v["muestra_hex"]))
    assert vp.encode().hex() == v["bytes_hex"]
    a = V["audio_packet"]
    ap = AudioPacket(a["flags"], a["seq"], a["pts_micros"], X(a["opus_hex"]))
    assert ap.encode().hex() == a["bytes_hex"]
    assert AudioPacket.decode(X(a["bytes_hex"])) == ap


def test_household_key_and_actions():
    hk = V["llave_de_la_casa"]
    key = X(hk["llave_hex"])
    assert household.hello_proof(key, X(hk["efimera_hex"]), X(hk["identidad_hex"])).hex() == hk["prueba_hello_hex"]
    assert household.deck_proof(key, hk["deck_ts"]) == hk["deck_header"]
    assert household.verify_deck(hk["deck_header"], key=key, now=hk["deck_ts"] + 60)
    assert sorted(P.SYSTEM_ACTIONS) == V["system_actions"]
