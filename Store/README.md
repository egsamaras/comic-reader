# The App Store version

`Nerd Reader.xcodeproj` builds the same source as `scripts/build-app.sh`, under the name Nerd Reader and inside Apple's sandbox.

What differs from Comic Reader:

- It can open only what you choose, so it asks once for each folder before it offers the next comic in it.
- It explains how to make it your default comic app instead of doing it, because the sandbox does not allow that.
- It keeps its own settings and reading places. It does not see those of Comic Reader.

To build it without a developer account, for this Mac only:

    xcodebuild -project "Store/Nerd Reader.xcodeproj" -scheme "Nerd Reader" -derivedDataPath build/store CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- build

## Putting it in the store

1. Join the [Apple Developer Program](https://developer.apple.com/programs/enroll/) (99 US dollars a year). As an individual, your legal name is shown as the seller.
2. In Xcode, open Settings, then Apple Accounts, and sign in.
3. Open `Nerd Reader.xcodeproj`. For each of the three targets, open Signing & Capabilities and choose your team. Xcode makes the certificates and registers the three identifiers.
4. In [App Store Connect](https://appstoreconnect.apple.com), add a new macOS app: name Nerd Reader, bundle ID `io.github.egsamaras.nerdreader`, and any SKU, such as `nerdreader`. This is the moment you learn whether the name is free. The bundle ID cannot be changed later.
5. If the app will cost money, accept the paid apps agreement and fill in the bank and tax details. For the European Union, say whether you are a trader; a trader's contact details are shown on the page.
6. Fill in the page from `listing.md`, add the pictures, answer the age and privacy questions, and set the price.
7. In Xcode, choose Product, then Archive, then Distribute App, then App Store Connect.
8. When the build appears in App Store Connect, choose it for the version, attach the sample comic to the review notes, and submit.

For each later upload, raise the build number (`CURRENT_PROJECT_VERSION`).
