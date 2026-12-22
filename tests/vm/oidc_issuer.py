"""A minimal OIDC issuer for the VM test. Test harness only.

  oidc_issuer.py setup DIR URL      keys, a self-signed certificate, discovery files
  oidc_issuer.py serve DIR PORT     serve DIR over HTTPS
  oidc_issuer.py token DIR URL AUD [wrong-key]   print a signed ID token
"""
import base64
import datetime
import http.server
import ipaddress
import json
import pathlib
import ssl
import sys
import time
import urllib.parse

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.x509.oid import NameOID


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def new_key(path):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    path.write_bytes(key.private_bytes(serialization.Encoding.PEM,
                                       serialization.PrivateFormat.PKCS8,
                                       serialization.NoEncryption()))
    return key


def setup(d, url):
    d.mkdir(parents=True, exist_ok=True)
    host = urllib.parse.urlparse(url).hostname
    tls_key = new_key(d / "tls.key")
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "hkc-test-issuer")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
            .public_key(tls_key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now).not_valid_after(now + datetime.timedelta(days=1))
            .add_extension(x509.SubjectAlternativeName([x509.IPAddress(ipaddress.ip_address(host))]), False)
            .add_extension(x509.BasicConstraints(ca=True, path_length=None), True)
            .sign(tls_key, hashes.SHA256()))
    (d / "tls.crt").write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    pub = new_key(d / "signing.key").public_key().public_numbers()
    new_key(d / "wrong.key")
    jwk = {"kty": "RSA", "alg": "RS256", "use": "sig", "kid": "hkc-test",
           "n": b64(pub.n.to_bytes((pub.n.bit_length() + 7) // 8, "big")), "e": b64(pub.e.to_bytes(3, "big"))}
    (d / "www/.well-known").mkdir(parents=True, exist_ok=True)
    (d / "www/jwks.json").write_text(json.dumps({"keys": [jwk]}))
    (d / "www/.well-known/openid-configuration").write_text(json.dumps({
        "issuer": url, "jwks_uri": url + "/jwks.json",
        "id_token_signing_alg_values_supported": ["RS256"],
        "response_types_supported": ["id_token"], "subject_types_supported": ["public"]}))


def serve(d, port):
    handler = lambda *a: http.server.SimpleHTTPRequestHandler(*a, directory=str(d / "www"))
    server = http.server.ThreadingHTTPServer(("0.0.0.0", int(port)), handler)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(d / "tls.crt", d / "tls.key")
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


def token(d, url, aud, wrong=False):
    key = serialization.load_pem_private_key((d / ("wrong.key" if wrong else "signing.key")).read_bytes(), None)
    now = int(time.time())
    head = b64(json.dumps({"alg": "RS256", "kid": "hkc-test", "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": url, "aud": aud, "sub": "test-user", "email": "test@hkc.test",
                           "groups": ["hkc-testers"], "iat": now, "exp": now + 600}).encode())
    sig = key.sign(f"{head}.{body}".encode(), padding.PKCS1v15(), hashes.SHA256())
    print(f"{head}.{body}.{b64(sig)}")


cmd, d = sys.argv[1], pathlib.Path(sys.argv[2])
if cmd == "setup":
    setup(d, sys.argv[3])
elif cmd == "serve":
    serve(d, sys.argv[3])
elif cmd == "token":
    token(d, sys.argv[3], sys.argv[4], len(sys.argv) > 5)
