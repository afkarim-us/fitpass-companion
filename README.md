# Fitpass Companion

I built this unofficial iOS app to improve my own experience using Fitpass Mexico. When I’m picking a class, I want to know three things quickly. Where’s the studio? Is there room? How late can I cancel if my plans change?

I wanted to avoid dark patterns in those everyday decisions. You can explore studios before signing in. The map asks for location access when you tap “Mi ubicación.” Booking and cancelling both ask for confirmation, and you can see the cancellation deadline before you commit when Fitpass supplies one.

## Class browser

<img src="docs/class-browser.jpg" alt="Fitpass Companion class browser in Mexico City showing search, filters, and available spots" width="340">

## Try it

1. Open `FPCompanion.xcodeproj` in Xcode on a Mac.
2. Select the **FPCompanion** scheme and an iPhone simulator running iOS 17 or later. Press **⌘R**.
3. Tap **Explorar** to browse. Sign in with your own Fitpass Mexico account to see your reservations.

For a physical iPhone, select your own team and a unique bundle identifier under **Signing & Capabilities**.

## How sign-in works

The app sends your credentials directly to `app-backend.fitpass.mx`. It saves the session in the iOS Keychain. You can inspect both steps in the [API client](Sources/API.swift) and [session storage](Sources/SessionVault.swift).

This is an independent personal project. Bookings, cancellations, and ratings use the live Fitpass service and still need end-to-end validation with a real account.
