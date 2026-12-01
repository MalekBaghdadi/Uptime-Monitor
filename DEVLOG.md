# DEVLOG

## Day 1: Mon Oct 19 – Tue Oct 20
**Goal:** Spring Boot app connected to PostgreSQL in Docker, `/actuator/health` = UP.

**Done**
- Generated the project at start.spring.io (Kotlin, Gradle Kotlin DSL, Spring Boot 4.1.1, Java 21, Web, Data JPA, PostgreSQL Driver, Actuator).
- Ran Postgres 18 in a Docker container with a named volume and a port mapping.
- Connected the app through `spring.datasource.*` in `application.properties`.

**What broke and how I fixed it**
- Code Runner tried to compile the file with `kotlinc`. Spring Boot apps are run through Gradle (`gradlew.bat bootRun`), so I stopped using Code Runner.
- "Failed to configure a DataSource": the properties weren't saved in VS Code. Turned on Auto Save.
- Postgres 18 moved its data directory, so the volume has to be mounted at `/var/lib/postgresql`, not `/var/lib/postgresql/data`.

**Tested failure:** stopped the Postgres container while the app ran. Health went DOWN, then recovered to UP after restarting it.
**Learned:** I ran Postgres as a container from the `postgres:18` image. The data lives in a named volume, so it survives deleting the container. Actuator's health check includes the database, so stopping the container turned it DOWN.

## Day 2: Oct 20 — Data model and Target entity

**Did:** Sketched Target and CheckResult. Wrote the Target entity and TargetRepository.
Hibernate created the `targets` table on startup; confirmed it in psql and tested
every constraint with raw SQL.

**Decisions:**
- Missing values are NULL, never fake values like 0 or -1
  (a timeout has no status code, and fake values corrupt averages).
- `up` is a separate boolean so uptime % is a simple count.
- Targets can be paused (active = false, history kept) or deleted (cascades to check results).
- `url` is unique, enforced by the database.

**Broke:**
- `.\gradlew.bat` failed in Git Bash: Bash treats `\` as an escape character. Use `./gradlew`.
- Project was nested one folder too deep; flattened it.
- "wrong name" error on bootRun: package lines still said `MalekBaghdadi` while folders
  were lowercase. Java packages are case-sensitive, Windows folders aren't.
  Fixed with case-sensitive search, two-step `git mv`, and `gradlew clean`.
- "no password was provided": forgot to run with the local profile
  (`--args="--spring.profiles.active=local"`).

**Learned:**
- Kotlin default values don't exist in the database.
- IDs are unique, not consecutive: failed inserts still use up a number.

**Notes for later:**
- varchar(255) may be too short for URLs (Thursday).
- Give the unique constraint a readable name (Thursday).
- App should use a non-superuser database user on the server.
## Day 3: Oct 21 — Target REST API

**Goal:** [your 2–3 sentences from Step 1]

**Did:** Built TargetController with POST /targets, GET /targets, GET /targets/{id},
DELETE /targets/{id}, and POST /targets/{id}/pause and /resume. Tested every endpoint
with curl.

**Decisions:**
- The API accepts a CreateTargetRequest DTO, not the entity, so clients can't set
  id or active.
- Pause/resume are action endpoints (POST /{id}/pause). Alternative: PATCH /{id}
  with {"active": false}.
- No service layer yet: the controller calls the repository directly. A service
  comes Friday, when there's real logic.
- Returning the entity as the response for now; a response DTO may come later.

**Broke (on purpose):**
| Test          | Got | Should be  |
|---------------|-----|------------|
| Duplicate URL | 500 | 409        |
| Missing url   | 400 | 400, but message is vague |
| GET /999      | 500 | 404 (pause/resume too) |
| DELETE /999   | 204 | 204 or 404, to decide |
| GET /abc      | 400 | 400        |
| PUT /targets  | 405 | 405, with Allow header |

**Learned:**
- Spring maps some exceptions to 4xx itself; anything it doesn't recognize becomes 500.
- deleteById silently ignores missing IDs (Spring Data 3+).
- DELETE is idempotent: repeating it leaves the same state.
- Spring Boot hides exception details in error responses by default, to avoid leaking internals.
- Kotlin non-null types reject missing JSON fields for free.

**Notes for Thursday:**
- 409 for duplicate URL, 404 for missing IDs, decide on DELETE /999.
- Clear error messages without leaking internals.
- Leftovers from Day 2: varchar(255) for URLs, readable name for the unique constraint.
cat >> DEVLOG.md << 'EOF'

## Day 4: Oct 21 — Validation and error responses

**Goal:** Make the API reject bad input with clear 4xx responses instead of 500s,
so a client always knows what it did wrong, without the server leaking internals.

**Did:** Added Bean Validation to CreateTargetRequest (name, url, interval rules).
Added GlobalExceptionHandler extending ResponseEntityExceptionHandler, so every error
uses RFC 9457 Problem Details. Added NotFoundException (404) and ConflictException (409).
Widened url to varchar(2048), name to varchar(100), renamed the unique constraint
to uk_targets_url.

**Scorecard:**
| Test                    | Day 3       | Day 4                          |
|-------------------------|-------------|--------------------------------|
| Duplicate URL           | 500         | 409                            |
| Missing url             | 400, vague  | 400 with field errors          |
| GET/pause/resume /999   | 500         | 404                            |
| DELETE /999             | 204         | 404                            |
| GET /abc                | 400         | 400, Problem Details format    |
| PUT /targets            | 405         | 405, Problem Details + Allow    |
| ftp:// URL, blank name  | accepted    | 400 with field errors          |
| URL of 300 chars        | too long    | 201 (limit now 2048)           |

**Decisions:**
- DELETE on a missing ID returns 404, consistent with GET/pause/resume.
  Still idempotent: idempotency is about server state, not identical responses.
- Duplicates checked twice: existsByUrl for a clear message, plus the DB unique
  constraint as a safety net against race conditions (two requests at once).
- Validation errors are 400 (Spring's default). Alternative: 422 for invalid values.
- Interval limited to 30-3600 seconds.
- URL check is shape only (http/https), not reachability.
- Keep @field: on annotations even though the compiler flag makes it optional.
- One generic NotFoundException in common/, reusable for CheckResult.

**Broke:**
- Missing url gave a vague 400: Kotlin's non-null String made Jackson fail before
  validation ran. Fixed by defaulting name and url to "", so @NotBlank catches them.
- Build failed with "Unresolved reference" x4 and "Expecting a top level declaration":
  an extra } closed the class early. The odd-one-out error was the real clue.
- Safety net test: disabled existsByUrl, duplicate reached Postgres, handler
  returned a generic 409 and logged the constraint details server-side.

**Learned:**
- Request layers: Jackson -> validation -> controller -> repository -> DB.
- ResponseEntityExceptionHandler converts all Spring MVC errors to Problem Details.
- Tomcat sends Connection: close after a 400 (it can't trust the rest of the stream).
- ddl-auto=update never changes or renames existing columns; schema changes
  needed manual ALTER TABLE. Migration tools (Flyway) exist for this.
- -Xannotation-default-target=param-property and -Xjsr305=strict in build.gradle.kts.
- Validation and DB limits must agree, or the DB throws after validation passes.

**Known limitations:**
- https://github.com and https://github.com/ count as different URLs
  (URL normalization: maybe in the buffer week).
- Explicit "url": null gives a generic "Failed to read request".

**Notes for Friday:**
- CheckResult entity; deleting a target must cascade to its results.
- Service layer arrives with the check logic.
- Target 12 points at a page that doesn't exist: useful as a broken target.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 5: Oct 21 — First real check of a URL

**Goal:** Make the app actually check a website: request its URL, time the answer,
and save the result, so there's real data to build uptime numbers on.

**Did:** Added the CheckResult entity (many results per target) and its repository.
Added CheckService, the first service layer, which requests a URL with Java's
HttpClient and saves the result. Added a temporary POST /targets/{id}/check endpoint
and a CheckResultResponse DTO.

**Decisions:**
- Up = status 200-399, after following redirects.
- GET request, not HEAD (some servers handle HEAD badly).
- Timeouts: 5 s to connect, 10 s for the response.
- Response time = until the status code arrives, not the whole page.
- Deleting a target deletes its results in the database (ON DELETE CASCADE via
  @OnDelete), in one statement instead of loading and deleting each row.
- The endpoint returns a DTO, not the entity (the lazy Target doesn't convert to JSON well).
- Manual check works on paused targets; the scheduler will skip them.
- No index on (target_id, checked_at) yet, on purpose: Week 6's load test should find it.

**Broke:**
- First check of GitHub took 32 s. curl showed the network was slow too
  (14 s to first byte, 21 s total). The check was also downloading the whole page.
  Switched to stopping the clock when the status code arrives: 535 ms.
- \d check_results said "not found": I checked before the app had finished starting.

**Tests:**
| Test                    | Result                                     |
|-------------------------|--------------------------------------------|
| GitHub                  | up, 200, ~0.5 s                            |
| Page that doesn't exist | down, 404                                  |
| Target 999              | 404 from our API                           |
| Domain .invalid         | down, no status, ConnectException          |
| Closed port 9999        | down, no status, ConnectException          |
| Delete target           | its 2 results deleted too                  |

**Learned:**
- @ManyToOne + @JoinColumn creates the foreign key column (target_id).
- JPA cascade = REMOVE loads every child row; @OnDelete lets Postgres do it in one go.
- curl -w can split time into DNS, connect, first byte and total.
- A response time that includes downloading the page measures the network, not the site.

**Known limitations / leftovers:**
- DNS failure and connection refused both show "ConnectException: no details";
  the real reason is inside the exception's cause (fix on Oct 27).
- The foreign key has a random name (fkjc1s...).

**Next:** Week 1 checkpoint recording, then Monday: @Scheduled checks every 60 s,
remove TempCheckController.
EOF


cat >> DEVLOG.md << 'EOF'

## Day 6: Oct 22 (plan: Mon Oct 26) — Scheduled checks

**Goal:** Today the app starts checking targets by itself. A scheduled job runs every 60 seconds,
checks every active target, and saves a result for each, so I no longer need to call an endpoint.
Paused targets are skipped, and the temporary check endpoint is removed.

**Did:** Turned on scheduling, added CheckScheduler and findByActiveTrue(), removed
TempCheckController. Added a User-Agent header to every check.

**Decisions:**
- fixedDelay (60 s after the last run finishes), not fixedRate, so runs never overlap.
- Every active target is checked each minute; intervalSeconds is ignored for now.
  Honoring it needs "when was this target last checked?", which comes Wed Oct 28.
- try/catch around each target, not the whole loop: one crash can't skip the others.
- One summary log line per run: count, time, up / down / crashed.

**Broke:**
- Wikipedia came back 403. Java's default User-Agent (Java-http-client/21) is blocked.
  curl proved it: our User-Agent got 200, Java's got 403. Fixed by sending
  "UptimeMonitor/0.1 (+repo link)".

**Tests:**
| Test                          | Result                                  |
|-------------------------------|-----------------------------------------|
| Normal run (4–5 targets)      | under 1 s                               |
| Paused target 12              | no new rows while paused                |
| Slow site (httpbin delay 8 s) | run went from 676 ms to 10,293 ms       |
| Wikipedia                     | 403 → 200 after the User-Agent fix      |

**Learned:**
- @Scheduled does nothing without @EnableScheduling.
- Spring's scheduler has one thread (scheduling-1), so checks run one after another.
- findByActiveTrue() becomes WHERE active = true (visible in the Hibernate log).
- fixedRate vs fixedDelay vs cron.
- A site can be up for a browser and "down" for a bot, based only on the User-Agent.
- Postgres shows timestamps in UTC (22:12 = 01:12 Beirut).

**Known limitations:**
- intervalSeconds ignored (Wed Oct 28).
- Sequential checks: one slow site delays all the others (Week 6: parallel checks).
- A site taking ~10 s flips between up and down because of the 10 s timeout (Tue Oct 27).
- Week 1 checkpoint video not recorded yet.

**Next:** Tue Oct 27: handle timeouts, connection refused, DNS and SSL errors properly,
and fix "ConnectException: no details".
EOF

cat >> DEVLOG.md << 'EOF'

## Day 7: Oct 22 — Failure handling

**Goal:** [your 2–3 sentences]

**Did:** Added an ErrorType enum and an error_type column. CheckService now walks the
exception's cause chain and labels each failure: DNS, CONNECTION_REFUSED, CONNECT_TIMEOUT,
REQUEST_TIMEOUT, SSL, HTTP_STATUS, INVALID_URL, OTHER. Added test targets 18–22.

**Decisions:**
- A separate error_type column, not just better messages: the type is for queries and
  alerts, the message is for people.
- EnumType.STRING, not the position number, so reordering the enum can't corrupt old rows.
- Classify most specific first (a connect timeout is also a timeout; DNS failures arrive
  wrapped in a ConnectException).
- Save only the outer error and the root cause: the middle ones repeat, and take(500)
  would cut the root cause, which is the useful part.
- 4xx/5xx answers are labeled HTTP_STATUS.

**Broke:**
- DNS failure and closed port both showed "ConnectException: no details". The real
  reason was two levels down: UnresolvedAddressException vs ClosedChannelException.
- The expired-certificate message repeated 3 times; the expiry date was only at the end.
- 10.255.255.1 is labeled REQUEST_TIMEOUT, not CONNECT_TIMEOUT. The gap between
  checked_at values showed each check took 10 s, so the 5 s connect timeout didn't fire
  (it did once). Cause unknown.

**Tests:**
| Target                     | Failure            | Label              |
|----------------------------|--------------------|--------------------|
| 18 nothing-here.invalid    | DNS                | DNS                |
| 14 localhost:9999          | closed port        | CONNECTION_REFUSED |
| 19 10.255.255.1            | no answer          | REQUEST_TIMEOUT (expected CONNECT_TIMEOUT) |
| 20 httpbin delay/15        | slow reply         | REQUEST_TIMEOUT    |
| 21 expired.badssl.com      | expired cert       | SSL                |
| 22 wrong.host.badssl.com   | cert for wrong host| SSL                |
| 12 missing page            | 404                | HTTP_STATUS        |

**Learned:**
- Exceptions wrap other exceptions (e.cause). The real reason is often at the bottom.
- HttpConnectTimeoutException is a kind of HttpTimeoutException, and
  UnresolvedAddressException is a kind of IllegalArgumentException, so order matters.
- Hibernate's auto-update added the column plus a CHECK rule listing the enum values.
  It won't update that rule if I add a value later: a reason to use Flyway.
- Gaps between checked_at values show how long each check took.
- Expired certificate vs hostname mismatch: two different SSL failures (Network+).

**Known limitations:**
- Connect timeout not reliable (target 19).
- Rows from before today have no error_type.
- The broken test targets add about 25 s to every run, since checks are sequential.

**Next:** Wed Oct 28: latest status endpoint, and honor intervalSeconds.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 8: Oct 22 — Latest status endpoint and per-target intervals

**Goal:** One request should show the current state of every target, and each target
should be checked on its own interval instead of all of them every minute. Both need
the same answer: "what was each target's last check?"

**Did:** Added GET /targets/status, which returns every target with its latest result
and one clear status: UP, DOWN, PAUSED or PENDING. The scheduler now wakes every 10 s
and checks only the targets that are due, honoring intervalSeconds.

**Decisions:**
- One query for "latest result per target" (Postgres DISTINCT ON), shared by the
  status endpoint and the scheduler.
- Native SQL, so the code is tied to Postgres. Accepted: it's the only database I use.
- PAUSED wins over the last result (an old "UP" would mislead).
  PENDING = active but never checked.
- The status page shows errorType, not the full error message.
- 10 s wake-up = the precision of intervals. Wake-ups with nothing due don't log.

**Found:**
- N+1 problem: the first version ran 1 query for targets + 1 per target
  (10 queries for 9 targets). The DISTINCT ON version runs 2, whatever the count.
- The scheduler's queries got mixed into my count. Told them apart by the
  "where active=true" filter.

**Tests:**
| Test                                  | Result                              |
|---------------------------------------|-------------------------------------|
| Status endpoint, 9 targets            | 10 queries → 2                      |
| All four states                       | UP 6, 11 · DOWN 12, 14 · PAUSED 18–22 · PENDING 23 (new) |
| GitHub, 120 s                         | gap 2:00.9                          |
| Example, 60 s                         | gaps 1:00.3 – 1:01.6                |
| Example NET, 30 s (changed in SQL live)| gaps 30.1 – 31.1 s, no restart      |

**Learned:**
- How to spot N+1 in the Hibernate log, and fix it with one query.
- DISTINCT ON keeps the first row per group; ORDER BY decides which row is first.
- Derived queries: findFirstByTargetIdOrderByCheckedAtDesc writes its own SQL.
- Window functions: LAG(...) OVER (PARTITION BY ... ORDER BY ...) to measure gaps
  between rows.
- Kotlin: when, smart casts, associate / associateBy.
- Reading target.id on a lazy relation doesn't load the target.
- Gaps land at 30.x s, not 30–40 s: wake-ups line up with the previous check.
  A 45 s interval would give ~50 s gaps.

**Known limitations:**
- Wake-ups with nothing due still run 2 queries: ~12 wasted queries a minute.
- DISTINCT ON reads the whole check_results table, which grows ~8,000 rows a day
  at current settings. Week 6: index on (target_id, checked_at).
- Checks are still sequential.
- No endpoint to change a target's interval (did it in SQL today).
- Connect timeout (target 19) still unexplained.

**Next:** Thu Oct 29: uptime % over the last 24 hours, as a SQL aggregation.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 9: Oct 22 — Uptime % over the last 24 hours

**Goal:** Show each target's uptime over the last 24 hours as a percentage, calculated
by Postgres in one query, and prove the numbers are right by checking the raw rows.

**Did:** Wrote the query in psql first, checked it by hand, then added GET /targets/uptime
(repository native query + projection interface + controller).

**Decisions:**
- Uptime = up checks / all checks in a rolling 24 h window, × 100, rounded to 2 decimals.
- Every target is listed. No checks in 24 h → uptimePercent = null ("no data", not 0% or 100%).
- Paused targets are included; their uptime covers only the checks they had.
- All math in SQL, returned through a projection interface (no entity needed).
- BigDecimal for the percentage, so 98.08 stays exact.

**Found:**
- GitHub and example.org each had 1 failed check, 2 s apart (Oct 21, 22:22 UTC).
  Two unrelated sites failing together = most likely my own network, not the sites.
  Can't prove it: the rows are from before Day 7's error_type fix ("ConnectException: no details").

**Broke (on purpose):**
- 24 h filter in WHERE instead of ON: the never-checked target disappeared. WHERE drops
  the LEFT JOIN's empty row because NULL >= anything is not true.
- COUNT(*) instead of COUNT(c.id): the never-checked target showed 1 check.
- Both gave believable output with no error.

**Tests:**
| Test                           | Result                                      |
|--------------------------------|---------------------------------------------|
| Hand check, GitHub             | 52 / 53 = 98.11 ✓                           |
| Hand check, Example            | 58 / 59 = 98.31 ✓                           |
| Never-checked target (24)      | 0 checks, uptimePercent null ✓              |
| curl vs psql, all 11 targets   | identical                                   |

**Learned:**
- GROUP BY + COUNT(*) FILTER (WHERE ...) to count a subset per group.
- 100.0 instead of 100 to avoid whole-number division.
- LEFT JOIN keeps rows with no match; conditions on the joined table go in ON.
- COUNT(column) skips NULLs, COUNT(*) doesn't.
- NULLIF(x, 0) avoids division by zero.
- Postgres lowercases unquoted aliases; quote them to keep camelCase for projections.
- Projection interfaces: Spring fills them by matching property names to column aliases.

**Known limitations:**
- Uptime counts checks, not time: hours when the app was off don't count at all.
- A target with a 30 s interval has twice the weight in rows of a 60 s one (fine per target,
  but not comparable as "minutes down").
- If my own network drops, every target looks down. Real monitors check from several places.
- The window is fixed at 24 h (no ?hours= parameter yet).
- Reads the whole check_results table, like DISTINCT ON. Week 6: index on (target_id, checked_at).

**Next:** Fri Oct 30: unit tests for the checker (success, timeout, error status), mocking the HTTP call.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 10 (Thu Oct 22, plan: Fri Oct 30): unit tests for the checker

**Goal:** (your 2–3 sentences)

**Did:** Moved HttpClient into a @Bean (HttpClientConfig) and injected it into CheckService.
Added MockK. Wrote CheckServiceTest: 6 unit tests that fake the HTTP call and the repository,
so they run with no network, database or Spring.

**Decisions:**
- MockK, not Mockito: made for Kotlin. Mockito's any() returns null, which breaks non-null params.
- HttpClient injected through the constructor, so the app gets the real one and tests get a fake.
- The repository is mocked too: save() just returns what it was given.
- Each test is arrange / act / assert. JUnit makes a new test object per test, so fakes never leak.

**Broke:**
- Put CheckServiceTest.kt in src/main: every MockK/JUnit import was "Unresolved reference".
  Test libraries (testImplementation) are only visible in src/test. Moved it.
- ./gradlew test fails on Spring's generated contextLoads(): it starts the whole app,
  and without the local profile there's no database. Fixing that is Day 11.
- On purpose: swapped the first two lines of classify(). The connect-timeout test failed
  (expected CONNECT_TIMEOUT, got REQUEST_TIMEOUT), the other 5 passed. Undid it with git restore.

**Tests:**
| Test                                   | Result |
|----------------------------------------|--------|
| 200 → up, no error                     | pass   |
| 500 → down, HTTP_STATUS                | pass   |
| Request timeout → REQUEST_TIMEOUT      | pass   |
| Connect timeout → CONNECT_TIMEOUT      | pass   |
| DNS wrapped in ConnectException → DNS  | pass   |
| Invalid URL → INVALID_URL, no request  | pass   |

**Learned:**
- Unit test (one class, fakes for everything else) vs integration test (real database etc.).
- A mock only does what you tell it: every { ... } returns / throws.
- Dependency injection is what makes code testable: you can't swap something a class builds itself.
- src/main vs src/test are separate source sets with separate dependencies.
- A test that never fails proves nothing: break the code once and watch it fail.
- Commit before experimenting, then git restore <file> undoes the experiment.

**Known limitations:**
- Tests prove the labels are right *given* an exception. They don't prove the real HttpClient
  throws those exceptions; the Day 7 manual tests with bad URLs covered that.
- responseTimeMs isn't really tested: the fake answers instantly.
- SSL and connection refused have no unit tests yet.
- ./gradlew test (all tests) still fails because of contextLoads(). Day 11.

**Next:** Mon Nov 2: an integration test against a real Postgres with Testcontainers.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 11 (Thu Oct 22, plan: Mon Nov 2): integration tests with a real Postgres

**Goal:** (your 2–3 sentences)

**Did:** Added Testcontainers. TestcontainersConfiguration starts a throwaway postgres:18
for any test that imports it. Fixed Spring's contextLoads() with it, and wrote UptimeQueryTest:
inserts check rows with a known answer and checks findUptimeLast24h() returns exactly that.
./gradlew test (all 8 tests) passes for the first time.

**Decisions:**
- Real Postgres, not H2: DISTINCT ON and COUNT(*) FILTER are Postgres-only, so H2 can't run them.
- Same version as the dev container (postgres:18), so tests and app run on the same database.
- @ServiceConnection: Spring reads the container's random port/user/password itself.
  No credentials in test config, and the real database is never touched.
- @DataJpaTest for the query test: only the database layer, no scheduler adding rows mid-test.
  Each test is rolled back, so the database stays empty between tests.
- The test sets checked_at itself (1–4 h, 25 h, 30 h ago) so the right answer is known in advance.

**Broke:**
- "Redundant call of conversion method" warnings: totalChecks/upChecks are already Long.
  Removed .toLong() and compared with 4L, 0L. uptimePercent is a BigDecimal, so .toDouble() stays.
- On purpose: moved the 24 h filter from ON to WHERE (the Day 9 mistake). The test failed at the
  target-id list: "Never checked" and "Only old checks" disappeared. Undid it with git restore.

**Tests:**
| Test                                     | Result |
|------------------------------------------|--------|
| contextLoads (whole app, real Postgres)  | pass   |
| Mostly up: 4 checks, 3 up, 75.00%        | pass   |
| 25 h-old row ignored                     | pass   |
| Never checked: kept, uptime null         | pass   |
| Only old checks: kept, uptime null       | pass   |
| 6 CheckService unit tests (Day 10)       | pass   |

**Learned:**
- Unit test = one class with fakes. Integration test = real pieces together (repository + Hibernate + Postgres).
- Testcontainers starts a container per test run and Ryuk cleans it up, even after a crash.
- contextLoads passing proves every bean wires up (it confirmed the Day 10 HttpClient refactor).
- saveAndFlush: native SQL reads the database directly, so rows must be sent before the query.
- Two test types = two Spring contexts = two Hikari pools and two containers.
- Kotlin: 4 is an Int, 4L is a Long, and assertEquals treats them as different.

**Known limitations:**
- Each Spring context starts its own container, so the full test run is slower than it needs to be.
- findLatestPerTarget() (DISTINCT ON) has no integration test yet.
- Tests need Docker running. GitHub Actions (Week 5) has Docker, so CI will work.

**Next:** Tue Nov 3: a multi-stage Dockerfile for the app, run against the Postgres container.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 12 (Oct 22–23, plan: Tue Nov 3): a multi-stage Dockerfile

**Goal:** (your 2–3 sentences)

**Did:** Wrote a two-stage Dockerfile: eclipse-temurin:21-jdk builds the jar with ./gradlew bootJar,
eclipse-temurin:21-jre runs it as a non-root user. Added .dockerignore. Created the uptime-net
network, connected the existing Postgres container to it, and ran the app container with the
database settings as env vars. Health UP, real targets returned, and the scheduler checks from
inside the container.

**Decisions:**
- Multi-stage: the JDK, Gradle and the source stay in stage 1. The final image is the JRE + one jar.
- bootJar, no tests in the image build: the integration tests need Docker, which the build doesn't have.
  Tests run locally and in CI (Week 5).
- Settings come in as env vars (SPRING_DATASOURCE_*), never baked into the image. Same image works anywhere.
- .dockerignore excludes application-local.properties: .gitignore doesn't apply to Docker, so the
  password would otherwise end up inside the jar.
- User-defined network: containers find each other by name through Docker's DNS. Compose works the same way.
- Non-root user. Exec-form ENTRYPOINT so docker stop shuts Spring down cleanly.
- Cache mount for /root/.gradle: libraries survive between builds without going into the image.

**Broke:**
- First build took 42 min: downloading both Java images, Gradle and all the libraries. One-time cost.
- On purpose: ran a copy with jdbc:postgresql://localhost:5432. "Connection to localhost:5432 refused",
  container Exited (1). Inside a container, localhost is the container itself. -p 5432:5432 publishes
  Postgres to Windows, not to other containers.

**Tests:**
| Check                                  | Result                                   |
|----------------------------------------|------------------------------------------|
| docker build                           | FINISHED (18/18)                         |
| /actuator/health from the container    | UP                                       |
| /targets/status                        | real targets, lastCheckedAt after start  |
| Both containers on uptime-net          | yes                                      |
| Database URL = localhost               | refused, Exited (1)                      |

**Learned:**
- Dockerfile = recipe, image = the built result, container = a running copy of an image.
- Each Dockerfile line is a layer; unchanged layers are reused on the next build.
- Every container has its own localhost.
- Refused = the host replied "port closed". Timeout = no reply at all.
- -p publishes a port to the host only.
- Spring maps env vars to properties (SPRING_DATASOURCE_URL → spring.datasource.url), and env vars win.

**Known limitations:**
- Password typed on the command line, so it's in shell history. Day 13: a .env file with Compose.
- Network setup is manual (network create + connect). Day 13: Compose does it.
- If Postgres isn't ready, the app exits instead of waiting. Day 13: health check.
- No JVM memory cap yet (-Xmx300m comes in Week 4).

**Next:** Wed Nov 4: docker-compose.yml with the app and Postgres, and README v1.
EOF

cat >> DEVLOG.md << 'EOF'

## Day 13 (Fri Oct 23, plan: Wed Nov 4): Docker Compose + README v1

**Goal:** (your 2–3 sentences)

**Did:** Wrote docker-compose.yml: postgres:18 with a named volume and a pg_isready health check,
and the app built from the Dockerfile, waiting for Postgres with condition: service_healthy.
Secrets in .env (gitignored), .env.example committed. Replaced the README with v1.
Removed Day 12's manual app container and uptime-net; stopped the old Postgres (data kept).

**Decisions:**
- Compose gets a fresh volume (uptime-monitor_pgdata), so it proves the app works from an empty
  database. The old container is stopped, not deleted: Days 1–12 history is in uptime-monitor-pgdata.
- Fixed project name (name: uptime-monitor): same container and volume names in any clone folder.
- Postgres published on 127.0.0.1 only: reachable from my machine, not from the network.
- Same user, password and database name as before, so bootRun, psql and tests work unchanged.
- restart: unless-stopped: containers come back after a crash or a reboot.

**Broke:**
- Stopped Postgres under the running app: health DOWN, app stayed up. Started it again: UP,
  the pool reconnected by itself. (Day 12: no database at startup = crash.)
- down then up: the first curl printed nothing. The request came before Spring finished starting,
  and -s hid the error. Container "Started" is not app "ready". Redid it with sleep 10 and -sS: data survived.
- down -v: volume deleted, targets gone ([]). That's the only command that loses data.
- Found an empty uptime-monitor/ folder in the project root (never tracked). Removed it.

**Tests:**
| Check                                    | Result                                 |
|------------------------------------------|----------------------------------------|
| docker compose up                        | Postgres healthy, then app started     |
| Empty database                           | Hibernate created both tables          |
| Example + GitHub / Broken                | UP / DOWN (DNS)                        |
| Stop Postgres while running              | health DOWN, app up; back to UP        |
| down + up                                | data kept                              |
| down -v                                  | data gone                              |
| Rebuild with no code change              | 2.6 s, every step cached               |

**Learned:**
- Compose = Day 12's manual steps in one file. One network per project; service names are DNS names.
- depends_on alone waits for the container to start; service_healthy waits for the health check.
- Named volumes survive down; down -v deletes them.
- Compose reads .env automatically to fill in ${...}.
- Container started is not app ready. curl -s hides errors; -sS shows them.

**Known limitations:**
- No health check on the app itself, so Docker can't tell when Spring is ready.
- Port 8080 is open on all interfaces. Nginx goes in front in Week 4.
- bootRun and the Compose app both want port 8080: run one at a time.
- .env has to be created by hand from .env.example on each machine.

**Next:** Thu Nov 5: AWS Free plan check, $1 budget alert, launch a t3.micro Ubuntu instance.
EOF


## Day 15 (Tue Nov 10, plan: Fri Nov 6): harden the server

**Goal:** (your 2–3 sentences)

**Did:** Created user malek (no password, in the sudo group, passwordless sudo via
/etc/sudoers.d/malek, checked with visudo -cf) and gave it my key. Locked down SSH with
/etc/ssh/sshd_config.d/10-hardening.conf: PermitRootLogin no, PasswordAuthentication no,
KbdInteractiveAuthentication no. Checked with sshd -T, applied with systemctl reload ssh.
Added ports 80 and 443 to the AWS security group. Enabled ufw with 22, 80, 443 (v4 and v6).

**Decisions:**
- My file is named 10-... so it wins over the cloud image's 60-... file (first value wins).
- Allowed 22 in ufw before enabling it, so it could not cut me off.
- Kept one SSH session open while changing SSH settings, as a way back in.
- Port 22 stays limited to my IP in the security group. Revisit on Nov 17 for GitHub Actions.
- The private key stays on my PC only, never on the server.

**Broke:**
- Ran my tests inside the server instead of on my PC, twice. The key is not on the server (good),
  and ssh to the server's own IP hung because port 22 only allows my PC's IP.
- Refused vs timed out: curl to port 8080 timed out (dropped by the firewall). Curl to port 80
  failed at once (reached the machine, nothing listening).
- Password login: Permission denied (publickey), no password prompt. Root login with the
  key: Permission denied (publickey).

**Known limitations:**
- 43 updates pending (24 security). setup.sh will apply them.
- Passwordless sudo: the key is the only lock, so the .pem must stay private.
- If my home IP changes, I am locked out of SSH until I edit the security group.
- The default ubuntu user still exists with the same key.
- Docker skips ufw rules, so the security group is the real wall for container ports.

**Next:** Mon Nov 9: start setup.sh (install Docker, add a 2 GB swap file, safe to run twice).

## Day 16 (Thu Nov 12, plan: Mon Nov 9): start setup.sh

**Goal:** (your 2–3 sentences)

**Did:** Wrote setup.sh with three parts, each safe to run twice: a 2 GB swap file
(/swapfile, chmod 600, mkswap, swapon, line in /etc/fstab), Docker from Docker's official
apt repo (docker-ce, compose plugin), and adding my user to the docker group. Copied it to
the server with scp and ran it as malek. Ran it twice: the second run changed nothing and
/etc/fstab has one swap line. After logging in again, docker ps and hello-world work
without sudo.

**Decisions:**
- Docker's official apt repo, not Ubuntu's docker.io, so I get the current version and the compose plugin.
- Run as malek with sudo inside the script. The script refuses to run as root.
- apt_get helper: no questions asked, and it waits if another apt job holds the lock.
- Each swap step (create, turn on, fstab) has its own check, so the script repairs only what is missing.
- .gitattributes forces LF line endings for .sh files, because CRLF breaks scripts on Linux.

**Broke:**
- Pasted the ssh line and "bash setup.sh" together. The second line was lost during login
  and nothing ran. Send the ssh line on its own.
- Ran setup.sh on my PC by mistake: "sudo: command not found". set -e stopped it at the
  first sudo line, so nothing changed.
- On purpose: swapoff /swapfile, then ran the script again. Only "Turning swap on" ran,
  and swap was back at 2 GB.

**Known limitations:**
- setup.sh only refreshes package lists. It does not install updates, although DEVLOG #15
  said it would. 14 updates are pending, and a kernel update needs a reboot.
- The docker group is basically root access. Anyone in it can take over the machine.
- The Docker check is "is the docker command there". A half-finished install would be skipped.
- If the script dies between creating the swap file and mkswap, a rerun skips creation and swapon fails.
- Not tested yet: swap and Docker coming back after a reboot.
- It does not remove old Docker packages first. A fresh Ubuntu image has none.

**Next:** Tue Nov 10 slot: finish setup.sh (clone the repo, start the stack with the JVM heap
capped at 300 MB, add package upgrades). Test it by destroying the instance and running the
script on a new one.

## Day 17 (Sat Nov 14, plan: Tue Nov 10): finish setup.sh

**Goal:** (your 2–3 sentences)

**Did:** Extended setup.sh: package upgrades, install git, clone the repo (or pull if it is
already there), create .env with a random database password, and start the stack with
sudo docker compose up -d --build. It also says when a reboot is needed. Added
JAVA_TOOL_OPTIONS=-Xmx300m to docker-compose.yml. Ran it on the server: first build took
210 s with no out-of-memory. Health was UP and /targets/status returned [] (empty database).
Ran it twice: the second run changed nothing, the .env fingerprint (md5sum) was identical,
and the build came from cache in 2 s.
Rebuild test: launched a temporary t3.micro (Ubuntu 24.04), copied setup.sh with scp and ran
it once as the ubuntu user. About 4 minutes of building, then health UP and both containers
up (Postgres healthy). Terminated the instance afterwards.

**Decisions:**
- Heap cap through JAVA_TOOL_OPTIONS in docker-compose.yml, not in the Dockerfile (exec-form ENTRYPOINT has no place for flags).
- .env gets a random password (openssl rand -hex 24), only if it does not exist. It is written to a temp file and moved, so it is never half-written.
- The script uses sudo for docker compose, because the docker group only works after a new login.
- The repo is cloned over https (it is public), so the server needs no Git keys.
- The rebuild test used a temporary second instance, not the real server, because hardening (user, SSH rules) is not in setup.sh.

**Broke:**
- I staged docker-compose.yml and setup.sh but never committed. The server cloned the old
  compose file and Java had no cap: grep JAVA_TOOL_OPTIONS found nothing. Fix: commit, push,
  run setup.sh again. Then env showed JAVA_TOOL_OPTIONS=-Xmx300m and the log said "Picked up".
- Typed the placeholder NEW-IP literally in ssh and scp: "Could not resolve hostname".
- The AWS console would not load for a long time. Cause unknown.

**Known limitations:**
- Java's default heap max is already about 25% of RAM (about 227 MB here), so -Xmx300m is a fixed number a bit above the default.
- With only the app and Postgres running, swap was already in use (about 130 MB). Prometheus and Grafana in Week 5 will be tight.
- The pending reboot is not done. Not tested: swap and the stack coming back after a reboot.
- setup.sh does not do the Day 15 hardening. A rebuilt server needs it by hand.
- If the clone is interrupted, a rerun fails because the folder exists without .git.
- On the fresh instance, apt still reported 6 packages "not upgraded" after the upgrade step. Not checked why.

**Next:** Wed Nov 11 slot: Nginx in front as a reverse proxy, and a free DuckDNS subdomain.

## Day 18 (Mon Nov 30, plan: Wed Nov 11): Nginx reverse proxy + DuckDNS

**Goal:** (your 2–3 sentences)

**Did:** Found that "8080:8080" in docker-compose.yml listened on 0.0.0.0 and [::] (ss -tlnp).
Docker writes its own firewall rules that run before ufw's, so ufw did not block it; only the
AWS security group did. Changed it to "127.0.0.1:8080:8080", like Postgres. Installed Nginx on
the server with apt as a reverse proxy: port 80 -> 127.0.0.1:8080. The config lives in the repo
(deploy/nginx/uptime-monitor.conf) and is copied to sites-available; the default site is removed.
Created uptime-monitor-mb.duckdns.org pointing at 13.60.35.197 (checked with nslookup).
From my PC: health UP and /targets/status through the name; POST gets 403.
Rebooted the server (pending since Day 17): swap, both containers and Nginx came back on their own.
Added Nginx to setup.sh and ran it on the server: config test passed, Done.

**Decisions:**
- Nginx runs on the server itself, not in Docker, so certbot can edit its config directly.
- Read-only from the internet: limit_except GET in Nginx, so POST and DELETE get 403. To add targets, SSH in and use localhost:8080.
- server_tokens off: headers and error pages say "nginx" without the version.
- Kept default_server so the bare IP still works; server_name is the DuckDNS name, for certbot.
- The config is copied from the repo, not linked, so editing the repo doesn't change the live site until setup.sh runs.

**Broke:**
- On purpose: stopped the app -> 502 Bad Gateway. Nginx error log: "connect() failed (111: Connection refused) while connecting to upstream".
- Right after starting the app, curl got "Connection reset by peer": Docker's port forwarder accepted, but Java wasn't listening yet. Waiting about 30 s fixed it.
- SSH dropped with "Connection reset by peer" after about 15 min idle. Fix: ServerAliveInterval 30 in ~/.ssh/config, plus a Host alias so I log in with "ssh uptime".
- A trailing backslash after "cat docker-compose.yml\" joined the next line: "cat: unknown option -- i".

**Known limitations:**
- HTTP only. HTTPS is next.
- The public IP changes if the instance is stopped and started (a reboot keeps it). DuckDNS would then need a manual update. An Elastic IP or a DuckDNS update job would fix that.
- No real login: the GET-only rule is the only protection, and every GET endpoint is public. When Prometheus metrics arrive in Week 5, block them in Nginx.
- The Nginx part of setup.sh was tested on the existing server only, not on a fresh instance.
- setup.sh rebuilt the image from scratch (277 s), likely because the base image changed upstream. Builds on a 1 GB server are slow.

**Next:** HTTPS with Let's Encrypt (certbot) and automatic renewal (plan: Thu Nov 12).

## Day 19 (Tue Dec 1, plan: Thu Nov 12): HTTPS with Let's Encrypt

**Goal:** (your 2–3 sentences)

**Did:** Installed certbot and its Nginx plugin from apt. Ran certbot --nginx for
uptime-monitor-mb.duckdns.org: Let's Encrypt checked the name over port 80 (HTTP-01 challenge)
and issued a certificate valid Dec 1, 2026 to Mar 1, 2027 (subject = my name, issuer = Let's
Encrypt YE1, checked with openssl s_client). certbot edited the live Nginx config: listen 443 ssl
with the certificate, plus a port-80 block that sends my name to https (301) and returns 404 for
anything else. Renewal: certbot.timer runs twice a day; certbot renew --dry-run succeeded.
Added certbot to setup.sh (--keep-until-expiring) and a conf.d file that hides the Nginx version
in every server block. Reran setup.sh: "Certificate not yet due for renewal", "Deploying certificate".

**Decisions:**
- certbot from apt with the Nginx plugin, like the rest of the server.
- The repo's Nginx config stays HTTP-only; certbot adds HTTPS to the live copy. setup.sh copies the repo config, then reruns certbot.
- No email (--register-unsafely-without-email): Let's Encrypt no longer sends expiry emails or stores addresses.
- server_tokens off now lives in /etc/nginx/conf.d, so it also covers certbot's block.

**Broke:**
- On purpose: https://13.60.35.197 -> SEC_E_WRONG_PRINCIPAL ("target principal name is incorrect"). The certificate is for the name, not the IP. http://13.60.35.197 -> 404.
- After certbot, the 404 page showed nginx/1.24.0 again: server_tokens off was only in my server block, not certbot's new one. Fix: hide-version.conf in conf.d.
- Ran setup.sh before git pull, so the old script ran: it copied the HTTP-only config back and HTTPS went down (port 443 "Could not connect", HTTP 200 with no redirect). Fix: pull, then run setup.sh again.
- A paste glitch put "[200~" in front of a command ("command not found"). Fix: Ctrl+C and paste again.
- systemctl list-timers opened a pager. q quits it; --no-pager skips it.

**Known limitations:**
- Each setup.sh run drops HTTPS for a few seconds (HTTP-only config, reload, then certbot re-adds HTTPS).
- The HTTPS part of the Nginx config is not in the repo; it only exists on the server.
- On a fresh server, certbot only works once DuckDNS points at the new IP. Otherwise the script stops there.
- If renewal ever breaks, nothing warns me before Mar 1, 2027. (Buffer-week idea: the monitor checks its own certificate.)
- The Docker image rebuilt from scratch again (124 s, new base image layers downloaded).

**Next:** backup.sh (daily pg_dump, keep the last 7) and cleanup.sh, both on cron (plan: Fri Nov 13).

## Day 20 (Tue Dec 1, plan: Fri Nov 13): backups, cleanup and cron

**Goal:** (your 2–3 sentences)

**Did:** Measured first: disk 9.8 of 19 GB used; Docker build cache 3.9 GB (3.3 GB reclaimable),
old images about 0; app log 5.6 MB in 8 hours (about 17 MB a day, no limit); journal 50 MB;
Nginx logs already rotated by logrotate (daily, 14 kept, compressed).
Wrote scripts/backup.sh: pg_dump inside the Postgres container, gzipped into ~/backups
(owner-only), written to .tmp then moved, keeps the newest 7. First backup: 37 KB.
Restore test: loaded it into a new database (restore_test): 2 targets in both, 3260 checks vs
3262 live (2 checks happened after the backup), then dropped it.
Wrote scripts/cleanup.sh (runs as root): removes unnamed images, build cache unused for 7 days,
and journal entries older than 14 days. First run freed 177 MB of build cache and 30 MB of
journal: disk 9.8 -> 9.6 GB.
docker-compose.yml: container logs capped at 10 MB x 3 files; SPRING_JPA_SHOWSQL=false on the
server, so the app log is one line per check round instead of every SQL query.
setup.sh installs cron and writes /etc/cron.d/uptime-monitor: backup daily at 03:15 UTC (as
malek), cleanup Sundays at 03:45 UTC (as root), output to the journal with logger.
Proved cron runs: a temporary every-minute file ran both jobs at 20:11 and 20:12 (journal tags
uptime-backup and uptime-cleanup), then I deleted it.

**Restore (for a real disaster):** stop the app, recreate the uptimemonitor database empty, then
gunzip -c BACKUP | docker compose exec -T postgres psql -U uptime -d uptimemonitor, start the app.

**Decisions:**
- pg_dump runs inside the container: it must match the server's version (18). Ubuntu's pg_dump is 16 and refuses newer servers. No password needed inside.
- Plain SQL + gzip: readable with zcat, restored with psql. Keep the newest 7 by count, so test runs count too.
- Cron jobs live in /etc/cron.d, written by setup.sh with the current user and repo path, so a rebuilt server gets them.
- Job output goes to the journal (logger -t), not to new log files that would need rotating.
- Log rotation by settings: Docker max-size/max-file for containers, logrotate for Nginx. cleanup.sh only trims the journal.
- Cron calls "bash script.sh" because Git on Windows doesn't keep the executable flag.
- Build cache filter until=168h keeps recent cache, so rebuilds stay fast.

**Broke:**
- On purpose: stopped Postgres and ran backup.sh -> 'service "postgres" is not running', exit code 1, no .tmp file left, the 3 old backups untouched (the "keep newest 7" part never ran). Started Postgres again, health UP.
- spring.jpa.show-sql=true printed formatted SQL every 10 s (about 17 MB a day). A 30 MB cap would have held under 2 days of history. Turned it off on the server (SPRING_JPA_SHOWSQL: dots become _, the dash is dropped).
- The first cleanup freed only 177 MB of the 3.3 GB "reclaimable" build cache. Reclaimable means "no image needs it", not "old": most of it was used in the last 7 days.

**Known limitations:**
- Backups are on the same disk as the database. If the server or disk is lost, the backups go too. Next level: copy them off the server (S3 or my PC).
- Nothing warns me if a backup fails; it only shows in the journal. Alerts come in Week 5.
- Root runs cleanup.sh from my home folder, which my user can edit. My user already has passwordless sudo, so this adds no new access.
- A setup.sh run that changes container settings recreates the containers (about 30 s down) and briefly drops HTTPS.
- About 3 GB of build cache stays until it is older than 7 days.
- The real 03:15 run is not checked yet: sudo journalctl -t uptime-backup --since today

**Next:** Week 5: a GitHub Actions workflow that runs the tests on every push and pull request (plan: Mon Nov 16).
