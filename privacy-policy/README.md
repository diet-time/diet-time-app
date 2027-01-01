# Diet Time privacy policy webpage

Standalone HTML5 and embedded CSS for Diet Time Restaurant, Qatar. Open
`index.html` directly in a browser. No installation, build, backend, JavaScript,
external stylesheet, fonts, images, analytics or tracking scripts are required.
The main application README and Flutter source are not changed by this deliverable.

## Draft status and owner review

The HTML contains customer-facing policy wording; internal technical details and
unconfirmed-practice review notes are kept in this README. It retains
`noindex, nofollow` metadata pending owner review. The document date is 1 January 2027.
Removing the visible draft notes does not confirm the business practices or
make the policy approved for publication.
It is not a declaration of legal compliance or App Store approval. Source review
cannot establish the production configuration, contracts or business procedures.

Resolve the following before publishing as a final policy or submitting the app:

1. **Identity and contact:** confirm Diet Time Restaurant is the correct operating
   entity, `https://diettime.com` is the correct website and the privacy mailbox
   `info@dietime.com` is monitored. The different spelling of the email domain
   is intentional here because it was supplied by the business; verify it.
2. **Deletion:** confirm a staffed email workflow, proportionate verification,
   complete account/associated-data deletion, active-subscription handling,
   exceptions, backups and processor requests. No in-app account-deletion flow
   was found in the reviewed Flutter/API source. Apple generally requires apps
   with account creation to let people initiate deletion **inside the app**;
   an email address or this webpage alone does not meet that requirement.
   Implement/verify the app flow before submission; do not claim it exists in
   the policy until it does. See [Apple’s account deletion guidance](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion).
3. **Wellness data and consent:** confirm the purposes, optional/required fields,
   access permissions and actual consent/withdrawal flows. Qatar Law No. 13 of
   2016 addresses personal data of a special nature, including health and
   children’s data, and associated permission requirements. Obtain Qatar legal
   review of the applicable classification, lawful processing conditions and
   any competent-authority permission; none is assumed by this page.
4. **Children:** establish the actual minimum age, whether children are served,
   and any guardian notice/consent requirements. The questionnaire accepts
   date-of-birth/age-related information; a questionnaire is not a verified age
   gate. No age threshold, exclusion policy or parental-consent flow was invented.
5. **Retention:** establish the actual rules for accounts, profiles, orders,
   Twilio records, audit/security logs, backups and legally retained records.
   Specify verified criteria or schedules in the final policy; no period is invented.
6. **Providers and transfers:** inventory live hosting/database/backup providers,
   countries, Google Maps/geocoding configuration, Twilio/WhatsApp settings and
   delivery arrangements. Confirm enabled customer and staff WhatsApp messages
   and their contents. Verify processor contracts, comparable privacy protections
   required by Apple, and applicable Qatar transfer requirements. No particular
   hosting company, data-residency guarantee or contractual safeguard is assumed.
7. **Security and disclosures:** check release builds and production logging,
   transport security, staff access and all SDK data flows. The page only states
   verified source-level controls; it makes no certification, encryption-at-rest,
   payment-provider, no-sale or other unverified operational claim.
8. **Store declarations:** reconcile this policy with the release app, App Store
   privacy disclosures, permission purpose strings, consent screens and privacy
   manifest. In particular, check email, wellness information, precise location,
   Google Maps SDK data and operational records. A manifest alone is not proof
   of a complete privacy inventory.
9. **Final text:** check the customer-facing wording against confirmed practices,
   set an actual effective or updated date, update metadata and remove the
   `noindex` tag when ready to publish. Preserve an accessible
   privacy policy and deletion contact. Consider an Arabic version for customers.

This owner review is necessary to satisfy the request to avoid inventing practices;
the remaining uncertainties are recorded above for review before publication.

## Source basis

The policy was grounded in these local implementation paths, not in assumptions
about installed production services:

| Evidence | What it supports |
| --- | --- |
| `lib/features/personalization/domain/customer_profile.dart` and `data/customer_profile_repository.dart` | Saved profile fields, allergens/preferences, BMI and nutrition-target data |
| `lib/features/checkout/presentation/customer_address_screen.dart` | Explicit current-location action, permission request, delivery pin, Google Maps and device geocoding |
| `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist` | Declared location permissions and purpose strings; review declarations against actual usage |
| `lib/core/storage/secure_storage_service.dart` | Sign-in token storage through `flutter_secure_storage` |
| `../diet-time-api/src/BuildingBlocks/DietTime.Infrastructure/TwilioPhoneOtpService.cs` | Twilio Verify with WhatsApp channel and phone/code verification |
| `../diet-time-api/src/BuildingBlocks/DietTime.Persistence/OrderWhatsAppNotificationSender.cs` | Configurable operational messages to customer/staff audiences |
| `../diet-time-api/src/Apis/DietTime.Meal.Api/Program.cs` and `Middleware/RequestAuditMiddleware.cs` | Authentication, request limiting and operational/audit infrastructure |
| `ios/Runner/PrivacyInfo.xcprivacy`, `pubspec.yaml` | Current declared data categories and SDK dependencies; these still require a release audit |

Flutter paths are relative to the application repository root. API paths refer to
the sibling API checkout used for the review. Email support data is included because
the supplied contact/deletion route invites email, not because an email field is
assumed to exist in every account form. No HealthKit integration or automatic
account-deletion capability is represented as implemented.

## Publish on GitHub Pages

### Recommended: a dedicated privacy-policy repository

1. Complete the owner review and finalise the policy first.
2. Create a repository such as `diet-time-privacy-policy` in the business’s GitHub
   account. Upload **the contents of this folder** (`index.html` and this README)
   to that repository’s root, not the enclosing `privacy-policy` folder. Do not
   upload the mobile/API repositories, credentials or customer data.
3. Open **Settings → Pages**. Under **Build and deployment**, select **Deploy from
   a branch**, choose the branch containing the files (for example `main`) and
   **/(root)**, then save. No custom workflow or build command is needed.
4. Wait for GitHub’s Pages deployment to complete. Open the URL shown in Pages,
   typically `https://<owner>.github.io/diet-time-privacy-policy/`.
5. Ensure **Enforce HTTPS** is enabled when available. Confirm the actual deployed
   page loads without a login and the email links work. Do not assume that the
   business website already points to this repository or configure DNS without
   the domain owner’s approval.
6. Use the final public HTTPS URL in App Store Connect and the app’s accessible
   privacy-policy link. Keep the contents accurate as the service changes.

GitHub’s available repository visibility options depend on the account plan.
Pages websites can be public even when their source repository is private.
GitHub logs visitor IP addresses for security; “no analytics on this page” does
not mean the hosting provider receives no connection information.

### If publishing from an existing repository

For this application repository, the root `index.html` redirects visitors to
`privacy-policy/`. Publish the branch containing both files from `/(root)` so
`https://diet-time.github.io/diet-time-app/` opens the privacy policy instead of
rendering the application README. The direct policy URL is
`https://diet-time.github.io/diet-time-app/privacy-policy/`.
Commit and push the root `index.html` and the `privacy-policy` folder, then wait
for the Pages deployment to finish. The application README does not need to be
edited or removed. These local changes do not update the hosted site until deployed.

Branch-based GitHub Pages sources support `/(root)` or `/docs`, not an arbitrary
`/privacy-policy` source folder. Either copy these two files to a dedicated
publishing branch’s root, or place the HTML at `docs/privacy-policy/index.html`
and choose `/docs` as the source. In the second case the policy URL is normally
`https://<owner>.github.io/<repository>/privacy-policy/`. Do not overwrite an
existing documentation home or change an existing site’s publishing source
without checking the effect on that site. A dedicated repository is simpler.

### App Store Support URL

The application repository also includes `support/index.html`, a public contact
page for Diet Time app issues, subscription/order enquiries and feedback.
Commit and push the `support` folder to the same root-published branch. After
GitHub Pages finishes deploying, open the following URL without signing in:

`https://diet-time.github.io/diet-time-app/support/`

Enter that HTTPS URL in App Store Connect under **English (U.K.) → Support URL**.
Use the webpage URL, rather than a `mailto:` address. Confirm the mailbox is
monitored and any additional business contact details required for the service
are accurate. No support hours or response-time promise is included.

If using a separate repository, also copy the `support` folder to its root and
adjust the public URL for that repository. Keep `support/` and `privacy-policy/`
as sibling folders so the support page's privacy links resolve correctly.

See [Apple's Support URL field description](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/).

## Review the page

Local Chromium checks passed at widths of 320, 390, 768 and 1440 pixels, including
200% text-size reflow, section targets, keyboard skip navigation, the email action
and print visibility. The page made zero external HTTP requests and produced no
browser errors. This verifies the local page, not a deployed site or legal compliance.

- Open `index.html` locally and check narrow/mobile and wide layouts, text zoom,
  keyboard navigation, the skip link, section links, email links and print preview.
- All typography is provided by system fonts. No browser network access is needed
  to read the local file. External websites are ordinary links, not loaded assets.
- The deletion button opens an email draft; it does not send email automatically,
  verify identity, submit a server request or delete an account.
- The page includes semantic landmarks, heading hierarchy, visible keyboard focus,
  reduced-motion support and print styling. These are accessibility provisions,
  not a certification of conformance.
- The HTML has a restrictive resource policy. No contact form, backend or cookie
  banner is needed for this dependency-free page. Reassess this if adding embeds,
  scripts, fonts, analytics or a different host.

## Official references used

- [Apple App Store Review Guidelines, section 5.1.1](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage)
- [Apple: initiating account deletion in the app](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion)
- [Qatar NCSA: Personal Data Privacy Protection Law](https://ncsa.gov.qa/en/pages/personal-data-privacy-personal-data-privacy-protection-law)
- [Qatar NCSA: Special Nature Processing guidance](https://assurance.ncsa.gov.qa/sites/default/files/library/2020-11/Special%20Nature%20Processing%20-%20Guideline%20for%20Regulated%20Entities%20%28English%29.pdf)
- [GitHub: configuring a Pages publishing source](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site)
- [GitHub: Pages and visitor IP logging](https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages)
- [GitHub: HTTPS for Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/securing-your-github-pages-site-with-https)

Check the current requirements when publishing. No site has been deployed by
creating these files.
