"""python3 -m unittest, from this folder. A fake Apple certifies the keys."""
import datetime
import unittest
from base64 import b64encode
from unittest.mock import patch

import cbor2
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from cryptography.x509.oid import NameOID

import attest

APP = "TEAM.app.test"


def certificate(name, key, issuer, issuer_key, ca=True, nonce=None):
    today = datetime.datetime.now(datetime.timezone.utc)
    names = [x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, n)]) for n in (name, issuer)]
    builder = (
        x509.CertificateBuilder().subject_name(names[0]).issuer_name(names[1]).public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(today - datetime.timedelta(days=1)).not_valid_after(today + datetime.timedelta(days=1))
        .add_extension(x509.BasicConstraints(ca, None), True)
    )
    if nonce:
        builder = builder.add_extension(x509.UnrecognizedExtension(attest.NONCE, b"\x30\x24\xa1\x22\x04\x20" + nonce), False)
    return builder.sign(issuer_key, SHA256())


class GateTests(unittest.TestCase):
    def setUp(self):
        self.root, self.intermediate, self.device = (ec.generate_private_key(ec.SECP256R1()) for _ in range(3))
        root = certificate("root", self.root, "root", self.root).public_bytes(Encoding.PEM)
        self.gate = attest.Gate(APP, bytes(32), root)

    def attestation(self, app=APP, aaguid=attest.PRODUCTION, root=None, challenge=None, signed=None):
        challenge = challenge or self.gate.challenge()["challenge"]
        key = self.device.public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
        id = attest.sha256(key)
        data = attest.sha256(app.encode()) + b"\x40" + bytes(4) + aaguid + b"\0\x20" + id
        nonce = attest.sha256(data, attest.sha256((signed or challenge).encode()))
        chain = [
            certificate("leaf", self.device, "intermediate", self.intermediate, False, nonce),
            certificate("intermediate", self.intermediate, "root", root or self.root),
        ]
        statement = {"x5c": [c.public_bytes(Encoding.DER) for c in chain]}
        content = cbor2.dumps({"fmt": "apple-appattest", "attStmt": statement, "authData": data})
        return {"challenge": challenge, "key": b64encode(id).decode(), "attestation": b64encode(content).decode()}

    def assertion(self, issued, key=None, app=APP):
        challenge = self.gate.challenge()["challenge"]
        data = attest.sha256(app.encode()) + b"\x40" + b"\0\0\0\x01"
        nonce = attest.sha256(data, attest.sha256(challenge.encode()))
        signature = (key or self.device).sign(nonce, ec.ECDSA(SHA256()))
        content = cbor2.dumps({"signature": signature, "authenticatorData": data})
        return {"challenge": challenge, "pass": issued, "assertion": b64encode(content).decode()}

    def refuses(self, action, body):
        with self.assertRaises(attest.Refused):
            action(body)

    def test_genuine_app(self):
        grant = self.gate.attest(self.attestation())
        self.assertTrue(self.gate.admits(grant["token"]))
        self.assertTrue(self.gate.admits(self.gate.renew(self.assertion(grant["pass"]))["token"]))

    def test_apple_root_is_intact(self):
        root = attest.Gate(APP, bytes(32)).root
        root.verify_directly_issued_by(root)

    def test_refused_attestations(self):
        stranger = ec.generate_private_key(ec.SECP256R1())
        self.refuses(self.gate.attest, self.attestation(app="TEAM.app.other"))
        self.refuses(self.gate.attest, self.attestation(aaguid=b"appattestdevelop"))
        self.refuses(self.gate.attest, self.attestation(root=stranger))
        self.refuses(self.gate.attest, self.attestation(signed="another challenge"))
        self.refuses(self.gate.attest, self.attestation(challenge="made.up.challenge"))
        self.refuses(self.gate.attest, self.attestation() | {"key": b64encode(bytes(32)).decode()})
        for body in ({}, [], None, {"challenge": 1}, self.attestation() | {"attestation": "AAAA"}):
            self.refuses(self.gate.attest, body)

    def test_refused_renewals(self):
        issued = self.gate.attest(self.attestation())["pass"]
        self.refuses(self.gate.renew, self.assertion(issued, key=ec.generate_private_key(ec.SECP256R1())))
        self.refuses(self.gate.renew, self.assertion(issued, app="TEAM.app.other"))
        self.refuses(self.gate.renew, self.assertion(issued[:-1] + "g"))
        self.refuses(self.gate.renew, self.assertion(self.gate.token()))
        self.refuses(self.gate.renew, {})

    def test_tokens(self):
        token = self.gate.token()
        for other in ("", "a", "..", "é.0.é", token + "0", self.gate.challenge()["challenge"], self.gate.seal("pass", b"")):
            self.assertFalse(self.gate.admits(other))
        self.assertFalse(attest.Gate(APP, bytes(31) + b"1").admits(token))
        later = attest.time.time() + attest.TOKEN_LIFE + 1
        with patch.object(attest.time, "time", return_value=later):
            self.assertFalse(self.gate.admits(token))


if __name__ == "__main__":
    unittest.main()
