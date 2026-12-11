const owner = "00000000-0000-0000-0000-000000000001";
const employee = "00000000-0000-0000-0000-000000000002";
const membership = "00000000-0000-0000-0000-000000000003";
const operation = "00000000-0000-0000-0000-000000000004";
const ownerEmail = "owner@example.com";
const employeeEmail = "employee@example.com";

function expect(value: unknown, message: string) {
  if (!value) throw new Error(message);
}

Deno.test("employee permissions isolate Sheets access and retries preserve payments and assignments", async () => {
  let handler!: (request: Request) => Promise<Response>;
  const serve = Deno.serve;
  const nativeFetch = globalThis.fetch;
  const settings = {
    SUPABASE_URL: "https://supabase.test",
    SUPABASE_ANON_KEY: "test-anon",
    SUPABASE_SERVICE_ROLE_KEY: "test-service-role",
    GOOGLE_OAUTH_CLIENT_ID: "test-client",
    GOOGLE_OAUTH_CLIENT_SECRET: "test-secret",
    EMPLOYEE_TOKEN_KEY: btoa("01234567890123456789012345678901"),
  };
  const previous = Object.fromEntries(
    Object.keys(settings).map((name) => [name, Deno.env.get(name)]),
  );
  let connection: Record<string, unknown> | undefined;
  let member: Record<string, unknown> | undefined;
  const activities = new Map<string, Record<string, unknown>>();
  const payments: unknown[][] = [];
  const tenantRow: unknown[] = [
    "tenant",
    "Tenant",
    "private phone",
    "building",
    "room-101",
    "old-bed",
    "900",
    "50",
    "2026-01-01",
    1,
    true,
  ];
  const beds = [
    ["old-bed", "room-101", "LOWER", "OCCUPIED"],
    ["new-bed", "room-102", "UPPER", "VACANT"],
  ];
  const rooms = [
    ["room-101", "building", "101"],
    ["room-102", "building", "102"],
  ];
  const tabs = [
    { title: "Tenants", sheetId: 10, gridProperties: { columnCount: 14 } },
    { title: "Bookings", sheetId: 11, gridProperties: { columnCount: 14 } },
    { title: "Beds", sheetId: 12, gridProperties: { columnCount: 4 } },
  ];
  const headers = new Map<string, unknown[]>();
  let gridExpansions = 0;
  let googleRequests = 0;
  let blocked = false;
  try {
    for (const [name, value] of Object.entries(settings)) {
      Deno.env.set(name, value);
    }
    Deno.serve = ((callback: typeof handler) => {
      handler = callback;
    }) as unknown as typeof Deno.serve;
    globalThis.fetch = async (input, init) => {
      const url = new URL(String(input));
      const method = init?.method ?? "GET";
      const json = () => JSON.parse(String(init?.body));
      if (url.pathname === "/auth/v1/user") {
        const token = new Headers(init?.headers).get("Authorization");
        if (token !== "Bearer employee" && token !== "Bearer owner") {
          return Response.json({}, { status: 401 });
        }
        const id = token === "Bearer owner" ? owner : employee;
        return Response.json({
          id,
          email: id === owner ? ownerEmail : employeeEmail,
          email_confirmed_at: "2026-01-01",
        });
      }
      if (url.pathname === "/auth/v1/admin/users" && method === "POST") {
        // Invites create the employee account with a temporary password.
        const body = json();
        expect(
          body.email === employeeEmail && body.email_confirm === true &&
            body.app_metadata?.must_change_password === true &&
            /^[A-Z2-9]{4}-[A-Z2-9]{4}$/.test(body.password),
          "Employee account must start with a temporary password",
        );
        return Response.json({ id: employee });
      }
      if (url.hostname === "oauth2.googleapis.com") {
        googleRequests++;
        return url.pathname === "/token"
          ? Response.json({ access_token: "private-owner-access-token" })
          : Response.json({
            email: ownerEmail,
            aud: settings.GOOGLE_OAUTH_CLIENT_ID,
            expires_in: 3599,
            scope:
              "https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.file",
          });
      }
      if (url.hostname === "sheets.googleapis.com") {
        expect(
          url.pathname.startsWith("/v4/spreadsheets/owner-sheet"),
          "Wrong sheet",
        );
        expect(
          new Headers(init?.headers).get("Authorization") ===
            "Bearer private-owner-access-token",
          "Wrong Google credential",
        );
        if (url.pathname.endsWith(":append")) {
          payments.push(json().values[0]);
          return Response.json({});
        }
        if (url.pathname.endsWith(":clear")) {
          payments.splice(0, 1);
          return Response.json({});
        }
        if (url.pathname.endsWith(":batchGet")) {
          const ranges = url.searchParams.getAll("ranges");
          expect(
            !ranges.some((range) =>
              (range === "Tenants!A2:P" || range === "Tenants!O1:P1") &&
              tabs[0].gridProperties.columnCount < 16 ||
              (range === "Bookings!A2:O" || range === "Bookings!O1") &&
              tabs[1].gridProperties.columnCount < 15
            ),
            "Employee action read beyond the legacy grid",
          );
          return Response.json({
            valueRanges: ranges.map((range) => ({
              values: headers.has(range) ? [headers.get(range)]
                : range === "Tenants!O1:P1" || range === "Bookings!O1" ? []
                : range.startsWith("Tenants") ? [tenantRow]
                : range.startsWith("Buildings") ? [["building", "Palm"]]
                : range.startsWith("Rooms") ? rooms
                : range.startsWith("Beds") ? beds
                : range.startsWith("Payments") ? payments
                : [],
            })),
          });
        }
        if (url.pathname.endsWith("/values:batchUpdate")) {
          for (const { range, values } of json().data) {
            if (range === "Tenants!O1:P1" || range === "Bookings!O1") {
              headers.set(range, values[0]);
            } else if (range === "Tenants!D2:F2") {
              tenantRow.splice(3, 3, ...values[0]);
            }
            else if (range === "Tenants!K2:L2") {
              tenantRow[10] = values[0][0];
              tenantRow[11] = values[0][1];
            } else if (range === "Tenants!P2") tenantRow[15] = values[0][0];
            else if (range === "Beds!D2") beds[0][3] = values[0][0];
            else if (range === "Beds!D3") beds[1][3] = values[0][0];
            else throw new Error(`Unexpected write ${range}`);
          }
          return Response.json({});
        }
        if (url.pathname.endsWith(":batchUpdate")) {
          gridExpansions++;
          for (const { appendDimension } of json().requests) {
            const tab = tabs.find((item) =>
              item.sheetId === appendDimension.sheetId
            );
            expect(
              tab && appendDimension.dimension === "COLUMNS",
              "Expected an additive grid expansion",
            );
            tab!.gridProperties.columnCount += appendDimension.length;
          }
          return Response.json({});
        }
        if (url.searchParams.has("fields")) {
          return Response.json({
            sheets: tabs.map((properties) => ({ properties })),
          });
        }
        return Response.json({ spreadsheetId: "owner-sheet" });
      }
      switch (url.pathname) {
        case "/rest/v1/subscriptions":
          expect(
            url.searchParams.get("user_id") === `eq.${owner}`,
            "Must use owner's membership",
          );
          return Response.json([{
            admin_blocked: blocked,
            trial_ends_at: "2099-01-01",
          }]);
        case "/rest/v1/storage_bindings":
          return Response.json([{
            spreadsheet_id: "owner-sheet",
            google_email: ownerEmail,
          }]);
        case "/rest/v1/workspace_employee_connections":
          if (method === "POST") {
            connection = json();
            return new Response(null, { status: 204 });
          }
          return Response.json(connection ? [connection] : []);
        case "/rest/v1/workspace_employees": {
          if (method === "POST") {
            member = { id: membership, employee_id: null, ...json() };
          }
          const match = member &&
            [...url.searchParams].every(([key, value]) =>
              key === "on_conflict" || key === "select" ||
              (value === "is.null"
                ? member?.[key] === null
                : `eq.${member?.[key]}` === value)
            );
          if (match && method === "PATCH") Object.assign(member!, json());
          const result = Response.json(match ? [member] : []);
          if (match && method === "DELETE") member = undefined;
          return result;
        }
        case "/rest/v1/profiles":
          return Response.json([{ business_name: "Test Bedspace" }]);
        case "/rest/v1/rpc/acquire_employee_write_lock":
          return Response.json(true);
        case "/rest/v1/workspace_employee_write_locks":
          return Response.json([]);
        case "/rest/v1/workspace_employee_activity": {
          if (method === "POST") {
            const entry = json();
            activities.set(entry.operation_id, entry);
            return Response.json([entry]);
          }
          const id = url.searchParams.get("operation_id")?.slice(3) ?? "";
          const activity = activities.get(id);
          if (method === "PATCH" && activity) Object.assign(activity, json());
          return Response.json(activity ? [activity] : []);
        }
      }
      throw new Error(`Unexpected fetch ${method} ${url.pathname}`);
    };
    await import("../supabase/functions/workspace-employees/index.ts");
    const call = (who: "owner" | "employee", action: string, fields = {}) =>
      handler(
        new Request("https://supabase.test/functions/v1/workspace-employees", {
          method: "POST",
          headers: { Authorization: `Bearer ${who}` },
          body: JSON.stringify({ action, ...fields }),
        }),
      );

    expect(
      (await call("owner", "connect", { refresh_token: "owner-refresh-token" }))
        .ok,
      "Owner connect failed",
    );
    expect(
      !JSON.stringify(connection).includes("owner-refresh-token"),
      "Refresh token was stored in plaintext",
    );
    expect(
      (await call("owner", "invite", {
        email: employeeEmail,
        permissions: ["collect_rent"],
      })).ok,
      "Invite failed",
    );
    expect(
      (await call("employee", "data", { workspace: membership })).status ===
        403,
      "Pending invite grants access",
    );
    expect(
      (await call("employee", "accept", { id: membership })).ok,
      "Invite acceptance failed",
    );
    const data =
      await (await call("employee", "data", { workspace: membership })).json();
    expect(
      data.tenants?.length === 1,
      "Employee cannot see the rent collection tenant",
    );
    for (
      const hidden of [
        "private phone",
        "payments",
        "private-owner-access-token",
        "owner-sheet",
      ]
    ) {
      expect(
        !JSON.stringify(data).includes(hidden),
        `Employee response disclosed ${hidden}`,
      );
    }
    const before = googleRequests;
    expect(
      (await call("employee", "void_payment", { workspace: membership }))
        .status === 403,
      "Missing permission was ignored",
    );
    expect(googleRequests === before, "Denied payment request reached Google");
    const fields = {
      workspace: membership,
      tenant: "tenant",
      operation,
      amount: 400,
      month: "2026-01",
      date: "2026-01-05",
    };
    const recorded = await call("employee", "collect", fields);
    expect(
      recorded.ok && (await recorded.json()).receipt === operation,
      "Payment or receipt failed",
    );
    expect((await call("employee", "collect", fields)).ok, "Retry failed");
    expect(
      payments.length === 1 && payments[0][2] === 400,
      "Payment retry added a duplicate",
    );
    expect(
      activities.get(operation)?.employee_email === employeeEmail &&
        activities.get(operation)?.completed_at,
      "Collector was not audited",
    );
    const due = await (await call("employee", "rent_due", { ...fields }))
      .json();
    expect(
      due.due === 500,
      "Rent due did not include the saved partial payment",
    );
    expect(
      (await call("owner", "update", {
        id: membership,
        permissions: ["void_payments"],
      })).status === 400,
      "Voiding requires explicit history access",
    );
    expect(
      (await call("owner", "update", {
        id: membership,
        permissions: ["payment_history", "void_payments"],
      })).ok,
      "Permission update failed",
    );
    expect(
      (await call("employee", "rent_due", fields)).status === 403,
      "Removed rent permission still works",
    );
    const history =
      await (await call("employee", "data", { workspace: membership })).json();
    expect(
      history.payments?.[0]?.amount === 400,
      "Payment history permission was not applied",
    );
    const voidOperation = "00000000-0000-0000-0000-000000000005";
    const correction = {
      workspace: membership,
      operation: voidOperation,
      payment: operation,
      reason: "Wrong payment",
    };
    expect(
      (await call("employee", "void_payment", correction)).ok,
      "Voiding failed",
    );
    expect(
      (await call("employee", "void_payment", correction)).ok,
      "Voiding retry failed",
    );
    expect(payments.length === 0, "Voided payment is still in Sheets");
    const details = activities.get(voidOperation)?.details as {
      original?: { amount: number };
      reason: string;
    };
    expect(
      details?.original?.amount === 400 && details?.reason === "Wrong payment",
      "Missing void audit details",
    );
    expect(
      (await call("owner", "update", {
        id: membership,
        permissions: ["bookings"],
      })).ok,
      "Booking permission update failed",
    );
    const assignment = {
      workspace: membership,
      operation: "00000000-0000-0000-0000-000000000006",
      tenant: "tenant",
      bed: "new-bed",
    };
    expect(
      (await call("employee", "assign_bed", assignment)).ok,
      "Bed assignment failed",
    );
    expect((await call("employee", "assign_bed", assignment)).ok, "Retry failed");
    expect(
      gridExpansions === 1 &&
        tabs[0].gridProperties.columnCount === 16 &&
        tabs[1].gridProperties.columnCount === 15 &&
        headers.get("Tenants!O1:P1")?.join(",") === "customer_id,room_history" &&
        headers.get("Bookings!O1")?.[0] === "customer_id",
      "Legacy grids and headers were not prepared before assignment",
    );
    const assignments = JSON.parse(String(tenantRow[15]));
    expect(tenantRow[5] === "new-bed", "Tenant still assigned to the old bed");
    expect(
      assignments.length === 2 &&
        assignments[0].room_name === "Room 101" &&
        assignments[0].dates_estimated === true &&
        assignments[1].room_name === "Room 102" &&
        assignments[1].building_name === "Palm" &&
        assignments[1].bed_name === "Upper bed 1" &&
        /^\d{4}-\d\d-\d\d$/.test(assignments[1].started_on),
      "Transfer did not preserve and date both assignments",
    );
    expect(
      (await call("employee", "check_out", {
        workspace: membership,
        tenant: "tenant",
        operation: "00000000-0000-0000-0000-000000000007",
      })).ok,
      "Checkout failed",
    );
    expect(
      tenantRow[10] === "FALSE" && beds[1][3] === "VACANT" &&
        JSON.stringify(assignments) === tenantRow[15],
      "Checkout changed the assignment history",
    );
    expect(gridExpansions === 1, "Checkout expanded an up-to-date grid");
    blocked = true;
    expect(
      (await call("employee", "data", { workspace: membership })).status ===
        403,
      "Blocked owner still allows employee access",
    );
    blocked = false;
    expect(
      (await call("owner", "remove", { id: membership })).ok,
      "Revocation failed",
    );
    expect(
      (await call("employee", "data", { workspace: membership })).status ===
        403,
      "Removed employee still has access",
    );
  } finally {
    Deno.serve = serve;
    globalThis.fetch = nativeFetch;
    for (const [name, value] of Object.entries(previous)) {
      if (value === undefined) Deno.env.delete(name);
      else Deno.env.set(name, value);
    }
  }
});
