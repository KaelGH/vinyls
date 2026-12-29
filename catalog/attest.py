"""Access to the catalogue, for the genuine app only (Apple's App Attest).

An iPhone proves once that its key belongs to the app, and gets a pass: that key, signed by this
server, which so has nothing to store about anyone. The pass and the key then get short-lived tokens.
"""
import hashlib
import hmac
import secrets
import time
from base64 import b64decode, b64encode

import cbor2
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

CHALLENGE_LIFE = 300
TOKEN_LIFE = 3600
NONCE = x509.ObjectIdentifier("1.2.840.113635.100.8.2")
PRODUCTION = b"appattest" + bytes(7)

# https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem
APPLE_ROOT = b"""-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----"""


class Refused(Exception):
    pass


def require(condition):
    if not condition:
        raise Refused


def sha256(*parts):
    return hashlib.sha256(b"".join(parts)).digest()


class Gate:
    def __init__(self, app_id, secret, root=APPLE_ROOT):
        self.app = sha256(app_id.encode())
        self.secret = secret
        self.root = x509.load_pem_x509_certificate(root)

    def challenge(self):
        return {"challenge": self.seal("challenge", secrets.token_bytes(16), CHALLENGE_LIFE)}

    def admits(self, token):
        try:
            self.unseal("token", token)
            return True
        except Refused:
            return False

    def attest(self, body):
        """First visit: a key of the Secure Enclave, certified by Apple as made by the app."""
        try:
            self.unseal("challenge", body["challenge"])
            key = self.attested_key(
                b64decode(body["attestation"], validate=True),
                b64decode(body["key"], validate=True),
                sha256(body["challenge"].encode()),
            )
        except Exception as error:  # Whatever is wrong in what was sent
            raise Refused from error
        return {"pass": self.seal("pass", key), "token": self.token()}

    def renew(self, body):
        """Later visits: the key of the pass signs the challenge."""
        try:
            self.unseal("challenge", body["challenge"])
            key = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), self.unseal("pass", body["pass"]))
            assertion = cbor2.loads(b64decode(body["assertion"], validate=True))
            data = assertion["authenticatorData"]
            require(data[:32] == self.app)
            key.verify(assertion["signature"], sha256(data, sha256(body["challenge"].encode())), ec.ECDSA(SHA256()))
        except Exception as error:
            raise Refused from error
        return {"token": self.token()}

    def attested_key(self, attestation, key_id, client_hash):
        attestation = cbor2.loads(attestation)
        data = attestation["authData"]
        leaf, intermediate = map(x509.load_der_x509_certificate, attestation["attStmt"]["x5c"])

        leaf.verify_directly_issued_by(intermediate)
        intermediate.verify_directly_issued_by(self.root)
        require(intermediate.extensions.get_extension_for_class(x509.BasicConstraints).value.ca)
        now = time.time()
        for certificate in (leaf, intermediate):
            require(certificate.not_valid_before_utc.timestamp() <= now <= certificate.not_valid_after_utc.timestamp())

        # The nonce is the only string of a small ASN.1 sequence, after 6 bytes of headers.
        require(leaf.extensions.get_extension_for_oid(NONCE).value.value[6:] == sha256(data, client_hash))
        key = leaf.public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
        require(sha256(key) == key_id)
        require(data[:32] == self.app)
        require(data[33:37] == bytes(4))
        require(data[37:53] == PRODUCTION)
        require(data[53:55] == b"\0\x20" and data[55:87] == key_id)
        return key

    def token(self):
        return self.seal("token", b"", TOKEN_LIFE)

    # A sealed value was made here, for this purpose, and hasn't expired.

    def seal(self, purpose, value, life=None):
        expiry = int(time.time()) + life if life else 0
        content = f"{b64encode(value).decode()}.{expiry}"
        return f"{content}.{self.mac(purpose, content)}"

    def unseal(self, purpose, sealed):
        content, _, mac = sealed.rpartition(".")
        require(hmac.compare_digest(mac.encode(), self.mac(purpose, content).encode()))
        value, expiry = content.split(".")
        require(expiry == "0" or time.time() < int(expiry))
        return b64decode(value)

    def mac(self, purpose, content):
        return hmac.new(self.secret, f"{purpose}:{content}".encode(), hashlib.sha256).hexdigest()
