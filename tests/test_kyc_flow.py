import os
import sys
import unittest
sys.path.insert(0, 'backend')

os.environ.setdefault("TESTING", "true")
os.environ.setdefault("ENVIRONMENT", "test")
from fastapi.testclient import TestClient
from app.main import app
from app.core.config import settings
settings.TESTING = True
settings.ENVIRONMENT = "test"


class TestKYCFlow(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._ctx = TestClient(app)
        cls.client = cls._ctx.__enter__()
        cls.client.post("/api/v1/auth/otp/send", json={"phone": "9800000001", "role": "vendor"})
        res = cls.client.post("/api/v1/auth/otp/verify", json={"phone": "9800000001", "otp": "123456", "role": "vendor"})
        assert res.status_code == 200, res.text
        cls.hdrs = {"Authorization": f"Bearer {res.json()['access_token']}"}

    @classmethod
    def tearDownClass(cls):
        cls._ctx.__exit__(None, None, None)

    def test_kyc_endpoints_require_auth(self):
        resp = self.client.post("/api/v1/kyc/pan", json={"pan": "ABCDE1234F"})
        self.assertIn(resp.status_code, (401, 403))

    def test_pan_honest_pending_without_cashfree_creds(self):
        resp = self.client.post("/api/v1/kyc/pan", headers=self.hdrs, json={"pan": "ABCDE1234F", "name": "Test Merchant"})
        self.assertEqual(resp.status_code, 200)
        data = resp.json()
        self.assertFalse(data["valid"])
        self.assertEqual(data["status"], "PENDING_MANUAL_REVIEW")
        self.assertEqual(data["kyc_status"], "pending_review")

    def test_pan_verification_invalid_format(self):
        resp = self.client.post("/api/v1/kyc/pan", headers=self.hdrs, json={"pan": "INVALID123", "name": "Test Merchant"})
        self.assertEqual(resp.status_code, 400)

    def test_aadhaar_otp_unavailable_without_gateway(self):
        resp = self.client.post("/api/v1/kyc/aadhaar/otp", headers=self.hdrs, json={"aadhaar_number": "987654321098"})
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json()["status"], "UNAVAILABLE")

    def test_aadhaar_otp_verify_unavailable_without_gateway(self):
        resp = self.client.post("/api/v1/kyc/aadhaar/verify", headers=self.hdrs, json={
            "otp": "123456",
            "ref_id": "cf_ref_test_123",
            "aadhaar_number": "987654321098",
        })
        self.assertEqual(resp.status_code, 503)


if __name__ == '__main__':
    unittest.main()
