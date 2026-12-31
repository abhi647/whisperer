# Whisperer release gates

## Private teleprompter

Open a synthetic presentation in a separate app. Use only dummy content. For Meet share the presentation tab. For Zoom and Teams select the presentation window. Keep the dashboard outside the share. On a second device verify the slide is visible and the overlay is absent before revealing any cues. Move the overlay across the slide, advance a cue, switch apps, hide with Shift-Option-Command-H and reopen. Confirm it starts concealed. Repeat after changing displays. Record each receiver result and client version. Never advertise full-display invisibility. The window-sharing flag detects SharePlay only.

## App Store

1. Register the bundle ID in the seller's Apple Developer team. Set the signing team, validate entitlements, supply an app icon and increment the build number.
2. Create a non-consumable named Whisperer Pro with product ID com.sevenbillionanalytics.whisperer.pro.lifetime. Set price, availability, localization and review screenshot. Complete paid agreements, banking and tax setup.
3. Test purchase, pending approval, cancellation, refund, offline launch and restore with StoreKit sandbox accounts. Confirm plain text remains free. No live product is provisioned by the code.
4. Document Apple Speech, optional Anthropic processing and Keychain storage in the privacy policy and App Store disclosures. Include support and deletion instructions. Review provider terms before distribution.
5. Validate a signed Release archive in Xcode Organizer. Test with TestFlight before review. Block release on missing receiver checks, audio route failures or unverified purchases.

## Imports

Transcript → Import reads local UTF-8 files. JSON accepts a transcript array or an object with a transcript array of text and optional speaker.display_name. TXT, VTT and SRT are text imports, not authenticated integrations. Test with actual exports from each advertised service before listing compatibility. Never bundle vendor API secrets.
