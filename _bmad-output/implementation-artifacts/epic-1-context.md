# Epic 1 Context: User Authentication & Vehicle Profile Management

<!-- Compiled from planning artifacts. Edit freely. Regenerate with compile-epic-context if planning docs change. -->

## Goal

Establish secure user onboarding, multi-role authentication (Customer and Mechanic/Service Provider), personal profile management, and multi-vehicle management with soft-deletion archival and offline caching. This epic lays the identity, Row Level Security (RLS), and vehicle data foundation required for booking workflows, service history tracking, and provider discovery across the rest of the application. Note on planning artifacts: only `epics.md` is present in the planning artifacts directory (no separate PRD, architecture, UX design, or product brief documents exist yet), so all context below is distilled strictly from `epics.md`.

## Stories

- Story 1.1: User Onboarding, Multi-Role Registration & Supabase Auth Integration
- Story 1.2: User Profile Editing & Role-Based Supabase RLS Security Policy
- Story 1.3: Vehicle Profile Management with Soft-Deletion Archival & Offline Caching

## Requirements & Constraints

- **Multi-role onboarding & auth:** Users must be able to register and authenticate using email/password or phone, select a role (Customer or Mechanic/Service Center), and switch or add service provider roles later.
- **Session persistence & token security:** Store JWT authentication tokens securely (`shared_preferences`/secure storage) and automatically refresh tokens in the background before expiration.
- **Profile management & data isolation:** Authenticated users can view and edit profile details (name, phone, avatar photo) in the `profiles` table. Supabase RLS policies must strictly isolate personal data to the owning user while allowing Mechanics to expose public service center details. Private storage buckets must use signed URLs.
- **Vehicle management & archival integrity:** Customers can add, edit, view, and archive multiple vehicles (make, model, year, license plate) in the `vehicles` table. Deletion must be soft (`is_deleted = true`) rather than destructive to preserve referential integrity for historical bookings.
- **Offline availability:** Profile and vehicle data must remain cached locally so customers can view vehicles and prepare bookings when offline, accompanied by a clear offline indicator banner and graceful degradation.
- **Performance:** Maintain 60 FPS UI rendering across onboarding, profile, and vehicle management flows.

## Technical Decisions

- **Framework & state management:** Flutter 3.2+ using Riverpod (`flutter_riverpod`, `riverpod_generator`, `NotifierProvider`) for reactive state, local vehicle/profile caching, and shared cross-feature providers.
- **Navigation:** Declarative routing with `go_router`, handling authenticated vs. unauthenticated flows and post-registration redirection to the home screen.
- **Backend & persistence:** `supabase_flutter` for Supabase Auth, PostgreSQL tables (`profiles`, `vehicles`), Storage (for user avatars via signed URLs where private), and role-scoped RLS policies.
- **Soft-deletion model:** Vehicles use an `is_deleted` boolean flag instead of row removal so archived vehicles stop appearing as active choices while remaining intact for past service records.
- **Testing & quality gates:** BDD widget testing (`bdd_widget_test`) integrated with CI/CD pipelines.

## UX & Interaction Patterns

- **Design system & motion:** Follow the automotive modern design system using Google Fonts, custom design tokens, and smooth transitions powered by `flutter_animate`.
- **Accessibility:** Enforce high-contrast color ratios, minimum 48dp touch targets, and semantic labels on all form controls and interactive elements.
- **Offline feedback:** Surface a clear offline banner when cached vehicle or profile data is displayed without network connectivity.

## Cross-Story Dependencies

- **Story 1.1 → Stories 1.2 & 1.3:** Supabase Auth registration, JWT session persistence, and initial `profiles` creation are prerequisites for RLS-protected profile updates and customer vehicle management.
- **Epic 1 → Epic 2 (Discovery):** Mechanic public service center exposure configured under Story 1.2 RLS policies supports map discovery, while Epic 2 supports guest exploration without requiring Story 1.1 login upfront.
- **Epic 1 → Epic 3 (Booking):** Cached vehicle lists and shared Riverpod providers from Story 1.3 directly feed vehicle selection during appointment scheduling.
- **Epic 1 → Epic 5 (Service History):** Soft-deletion archival (`is_deleted = true`) in Story 1.3 ensures per-vehicle service history logs remain intact after a vehicle is archived.
