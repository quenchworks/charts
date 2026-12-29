# Run by the init container "openid" at every start: the provider, the organization that its people join, and the
# first owner. Rows that exist are found again, so a renamed organization or a changed role stays as it is.
import os
from allauth.account.models import EmailAddress
from allauth.socialaccount.models import SocialAccount, SocialApp
from django.db import connection, transaction
from django.utils.text import slugify
from apps.organizations_ext.models import Organization, OrganizationSocialApp
from apps.users.models import User

e = os.environ
with transaction.atomic():
    connection.cursor().execute("select pg_advisory_xact_lock(1733)")  # one replica at a time
    app, _ = SocialApp.objects.update_or_create(
        provider="openid_connect", provider_id=e["OPENID_ID"],
        defaults={"name": e["OPENID_NAME"], "client_id": e["OPENID_CLIENT_ID"], "secret": e["OPENID_CLIENT_SECRET"],
                  "settings": {"server_url": e["OPENID_SERVER_URL"], "oauth_pkce_enabled": True}})
    link = OrganizationSocialApp.objects.filter(social_app=app).first()
    if not link:
        name = e["OPENID_ORGANIZATION"]
        org = Organization.objects.filter(slug=slugify(name), is_deleted=False).first() or Organization.objects.create(name=name)
        link = OrganizationSocialApp.objects.create(organization=org, social_app=app, is_public=True)
    org, uid, email = link.organization, e["OPENID_OWNER_UID"], e["OPENID_OWNER_EMAIL"]
    if uid and not org.users.exists():
        user = User.objects.filter(email=email).first() or User.objects.create_superuser(email, e.get("OPENID_OWNER_PASSWORD") or None)
        SocialAccount.objects.get_or_create(provider=app.provider_id, uid=uid, defaults={"user": user})
        EmailAddress.objects.get_or_create(user=user, email=email, defaults={"primary": True, "verified": True})
        org.add_user(user)
        print("made", email, "the owner of", org.slug)
print("sign-in with", app.name, "is set up for", org.slug)
