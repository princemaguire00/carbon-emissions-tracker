Carbon Pledge Tracker (independent Clarity contract)

Overview
Adds a standalone carbon-pledge contract enabling users to set, update, and cancel carbon reduction pledges, with robust validation and read-only views.

Technical Implementation
- New contract: contracts/carbon-pledge.clar
- Map: pledges { owner: principal } -> { target, progress, created-at, updated-at, active }
- Public functions: create-pledge, update-progress, cancel-pledge
- Read-only: get-pledge, has-met
- Error constants: u100..u103
- No cross-contract calls or traits

Testing & Validation
• ? Contract passes clarinet check
• ? npm test succeeds
• ? GitHub Actions CI added (clarinet:latest check)
• ? Error constants and safe data types used
