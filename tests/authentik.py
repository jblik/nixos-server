import os
from pathlib import Path

from django.apps import apps
from django.contrib.auth.models import AnonymousUser
from django.test import Client

from authentik.blueprints.v1.importer import Importer
from authentik.core.models import Application, Group, User
from authentik.outposts.models import Outpost
from authentik.policies.engine import PolicyEngine
from authentik.providers.oauth2.models import OAuth2Provider
from authentik.providers.proxy.models import ProxyProvider


apps.get_app_config("authentik_crypto").self_signed()
apps.get_app_config("authentik_outposts").embedded_outpost()
content = (Path(os.environ["AUTHENTIK_BLUEPRINTS_DIR"]) / "local/server.yaml").read_text()


def apply_blueprint():
    importer = Importer.from_string(content)
    valid, logs = importer.validate()
    assert valid, logs
    assert importer.apply()


apply_blueprint()
owner = User.objects.get(username="jblik")
assert owner.is_superuser
assert owner.check_password("test-only-user-password")
owner.set_password("test-only-changed-password")
owner.save()
apply_blueprint()
owner.refresh_from_db()
assert owner.check_password("test-only-changed-password")

member = User.objects.create(username="member", email="member@example.com")
member.groups.add(Group.objects.get(name="sso-users"))
outsider = User.objects.create(username="outsider")

for application in Application.objects.filter(slug__in=["immich", "paperless", "forgejo", "open-webui", "notes", "server"]):
    for user, allowed in [(owner, True), (member, True), (outsider, False), (AnonymousUser(), False)]:
        engine = PolicyEngine(application, user)
        engine.use_cache = False
        assert engine.build().result.passing == allowed, (application.slug, user)

for application in Application.objects.exclude(slug__in=["immich", "paperless", "forgejo", "open-webui", "notes", "server"]):
    assert PolicyEngine(application, owner).build().result.passing
    assert not PolicyEngine(application, member).build().result.passing

outpost = Outpost.objects.get(managed="goauthentik.io/outposts/embedded")
assert outpost.providers.count() == ProxyProvider.objects.count()
assert outpost.config.authentik_host == "https://auth.steenblik.ch/"

client = Client(HTTP_HOST="auth.steenblik.ch")
for provider in OAuth2Provider.objects.exclude(pk__in=ProxyProvider.objects.values("pk")):
    slug = provider.application.slug
    response = client.get(f"/application/o/{slug}/.well-known/openid-configuration", secure=True)
    assert response.status_code == 200, (slug, response.content)
    assert response.json()["issuer"] == f"https://auth.steenblik.ch/application/o/{slug}/"
    response = client.get("/application/o/authorize/", {
        "client_id": provider.client_id,
        "redirect_uri": "https://untrusted.example/callback",
        "response_type": "code",
        "scope": "openid",
    }, secure=True)
    assert response.status_code == 400, (slug, response.status_code)

print("Blueprint reapplication, account preservation, access policies, issuers, and redirect validation passed.")
