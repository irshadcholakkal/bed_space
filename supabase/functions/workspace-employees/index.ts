import { database, required } from "../_shared/backend.ts";
import { refreshGoogleAccess } from "../_shared/google-session.mjs";
import { ownerRefreshToken } from "../_shared/google-vault-store.ts";

const permissions = [
  "occupancy",
  "bookings",
  "collect_rent",
  "payment_history",
  "void_payments",
  "edit_tenants",
  "expenses",
];
/// Expense types an employee may record. Refunds stay with the owner's
/// checkout flow, which links them to the tenant.
const expenseTypes = [
  "RENT",
  "SEWA",
  "MAINTENANCE",
  "INTERNET",
  "CLEANING",
  "OTHER",
];
const phonePattern = /^[+\d\s().-]{6,32}$/;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const monthPattern = /^\d{4}-(0[1-9]|1[0-2])$/;
const datePattern = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;
type Row = (string | number | boolean)[];
type Input = Record<string, unknown>;

class RequestError extends Error {
  constructor(message: string, readonly status = 400) {
    super(message);
  }
}

function query(table: string, filters: Record<string, string>, extra = "") {
  return `${table}?${new URLSearchParams(Object.fromEntries(
    Object.entries(filters).map(([key, value]) => [key, `eq.${value}`]),
  ))}${extra}`;
}
async function change(
  path: string,
  method: string,
  body?: unknown,
  prefer?: string,
) {
  return await database(path, {
    method,
    body: body === undefined ? undefined : JSON.stringify(body),
    ...(prefer ? { headers: { Prefer: prefer } } : {}),
  });
}
async function key() {
  const bytes = Uint8Array.from(
    atob(required("EMPLOYEE_TOKEN_KEY")),
    (char) => char.charCodeAt(0),
  );
  if (bytes.length !== 32) throw new Error("Invalid employee encryption key");
  return await crypto.subtle.importKey("raw", bytes, "AES-GCM", false, [
    "encrypt",
    "decrypt",
  ]);
}
function encode(bytes: Uint8Array) {
  return btoa(String.fromCharCode(...bytes));
}
function decode(value: string) {
  return Uint8Array.from(atob(value), (char) => char.charCodeAt(0));
}
async function encrypt(token: string, owner: string) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const text = new TextEncoder();
  const cipher = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: text.encode(owner) },
    await key(),
    text.encode(token),
  );
  return `${encode(iv)}.${encode(new Uint8Array(cipher))}`;
}
async function decrypt(token: string, owner: string) {
  const [iv, cipher] = token.split(".");
  const plain = await crypto.subtle.decrypt(
    {
      name: "AES-GCM",
      iv: decode(iv),
      additionalData: new TextEncoder().encode(owner),
    },
    await key(),
    decode(cipher),
  );
  return new TextDecoder().decode(plain);
}
async function googleToken(refreshToken: string, email: string) {
  try {
    return (await refreshGoogleAccess({
      refreshToken,
      email,
      clientId: required("GOOGLE_OAUTH_CLIENT_ID"),
      clientSecret: required("GOOGLE_OAUTH_CLIENT_SECRET"),
    })).access_token;
  } catch (error) {
    // Keep the real reason in the logs; a server setup error looks the same
    // to the employee but is not fixed by reconnecting.
    console.error(
      "workspace-employees google",
      (error as Error)?.name,
      String((error as Error)?.message ?? error).slice(0, 200),
    );
    throw new RequestError(
      "The workspace owner needs to sign in to Bedspace with Google again.",
      503,
    );
  }
}
async function storage(owner: string) {
  const [subscription] = await database(
    query("subscriptions", { user_id: owner }),
  );
  if (
    !subscription || subscription.suspended || subscription.admin_blocked ||
    Math.max(
        Date.parse(subscription.trial_ends_at),
        Date.parse(subscription.paid_until || subscription.trial_ends_at),
      ) <= Date.now()
  ) {
    throw new RequestError("The workspace membership is inactive.", 403);
  }
  const [binding] = await database(
    query("storage_bindings", { user_id: owner }),
  );
  if (!binding) {
    throw new RequestError("The owner needs to connect a workspace.", 409);
  }
  return binding;
}

/// The owner's current workspace spreadsheet and a Google access token for it.
///
/// Employees always work in the spreadsheet the owner uses now. The token is
/// the owner's own Google connection (kept fresh whenever they sign in or
/// reconnect in Settings). The copy saved by the older "Connect Google for
/// employees" step is only a fallback, and only while it is for the same
/// spreadsheet and Google account.
async function ownerSheet(owner: string) {
  const binding = await storage(owner);
  const current = await ownerRefreshToken(owner).catch(() => null);
  const [connection] = await database(
    query("workspace_employee_connections", { owner_id: owner }),
  );
  const saved = connection &&
      connection.spreadsheet_id === binding.spreadsheet_id &&
      connection.google_email === binding.google_email
    ? await decrypt(connection.encrypted_refresh_token, owner).catch(() =>
      null
    )
    : null;
  const tokens = [...new Set([current, saved].filter((t): t is string => !!t))];
  if (!tokens.length) {
    throw new RequestError(
      "The workspace owner needs to sign in to Bedspace with Google again.",
      503,
    );
  }
  let failure: unknown;
  for (const refresh of tokens) {
    try {
      return { binding, token: await googleToken(refresh, binding.google_email) };
    } catch (error) {
      failure = error;
    }
  }
  throw failure;
}

type DrivePermission = {
  id: string;
  type: string;
  role: string;
  emailAddress?: string;
  domain?: string;
  displayName?: string;
  permissionDetails?: { inherited?: boolean }[];
};

/// Who besides the owner can open a Drive file directly. The spreadsheet must
/// stay owner-only: employees work through Bedspace, never in Google Sheets.
async function driveSharing(fileId: string, token: string) {
  const response = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}` +
      "/permissions?supportsAllDrives=true&fields=permissions(id,type,role," +
      "emailAddress,domain,displayName,permissionDetails(inherited))",
    {
      headers: { Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(15000),
    },
  );
  // 403/404: a file Bedspace did not create (drive.file cannot see it).
  if (!response.ok) return null;
  const { permissions = [] } = await response.json() as {
    permissions?: DrivePermission[];
  };
  return permissions.filter((p) => p.role !== "owner").map((p) => ({
    id: p.id,
    type: p.type,
    role: p.role,
    who: p.type === "anyone"
      ? "Anyone with the link"
      : p.type === "domain"
      ? `Everyone at ${p.domain ?? "a domain"}`
      : p.emailAddress || p.displayName || "Someone",
    inherited: p.permissionDetails?.some((d) => d.inherited) ?? false,
  }));
}

/// The owner's spreadsheet and workspace folder, with who else can open each.
async function sheetPrivacy(owner: string) {
  const { binding, token } = await ownerSheet(owner);
  const files = [
    { kind: "sheet", id: String(binding.spreadsheet_id) },
    ...(binding.drive_folder_id
      ? [{ kind: "folder", id: String(binding.drive_folder_id) }]
      : []),
  ];
  const checked = await Promise.all(files.map(async (file) => {
    const shared = await driveSharing(file.id, token);
    return { kind: file.kind, checked: shared !== null, shared: shared ?? [] };
  }));
  return {
    token,
    files,
    result: {
      private: checked.every((file) => file.shared.length === 0),
      files: checked,
    },
  };
}

/// Whether employees can reach the owner's spreadsheet, without calling
/// Google: a spreadsheet is set up and the owner's Google connection is saved.
async function sheetStatus(owner: string) {
  const [binding] = await database(
    query("storage_bindings", { user_id: owner }, "&select=spreadsheet_id,google_email"),
  );
  const [vault] = await database(
    query("google_connections", { owner_id: owner }, "&select=owner_id"),
  ).catch(() => []);
  const [legacy] = await database(
    query("workspace_employee_connections", { owner_id: owner }, "&select=spreadsheet_id,google_email"),
  );
  const legacyMatches = !!binding && legacy?.spreadsheet_id === binding.spreadsheet_id &&
    legacy?.google_email === binding.google_email;
  const ready = !!binding && (!!vault || legacyMatches);
  return {
    connected: ready,
    sheet: binding
      ? { spreadsheet_id: binding.spreadsheet_id, google_email: binding.google_email }
      : null,
    access: !binding ? "no_sheet" : ready ? "ready" : "reconnect",
  };
}

/// A random temporary password such as "K7PX-29QM": easy to read out or
/// type, with no look-alike characters (0/O, 1/I/L). Unique per employee.
function temporaryPassword() {
  const alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
  const chars: string[] = [];
  // Rejection sampling keeps every character equally likely.
  const limit = 256 - (256 % alphabet.length);
  while (chars.length < 8) {
    for (const byte of crypto.getRandomValues(new Uint8Array(16))) {
      if (byte < limit && chars.length < 8) {
        chars.push(alphabet[byte % alphabet.length]);
      }
    }
  }
  return `${chars.slice(0, 4).join("")}-${chars.slice(4).join("")}`;
}

/// Supabase Auth administration (service role), for employee accounts.
function authAdmin(path: string, init: RequestInit = {}) {
  const key = required("SUPABASE_SERVICE_ROLE_KEY");
  return fetch(`${required("SUPABASE_URL")}/auth/v1/admin/${path}`, {
    ...init,
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      "Content-Type": "application/json",
    },
    signal: AbortSignal.timeout(15000),
  });
}

/// Creates the invited employee's Bedspace account with a temporary password
/// they must change at first sign-in. An email that already has an account is
/// left untouched (they keep their own password): returns null then.
async function createEmployeeAccount(
  email: string,
  owner: string,
  name: string,
) {
  const password = temporaryPassword();
  const response = await authAdmin("users", {
    method: "POST",
    body: JSON.stringify({
      email,
      password,
      email_confirm: true,
      user_metadata: { display_name: name, account_type: "employee" },
      // app_metadata can only be changed by the server, so the employee
      // cannot skip the password change by editing their own profile.
      app_metadata: { must_change_password: true, invited_by: owner },
    }),
  });
  if (response.ok) {
    const account = await response.json();
    return { password, accountId: String(account.id ?? account.user?.id ?? "") };
  }
  const detail = (await response.text().catch(() => "")).toLowerCase();
  if (
    response.status === 422 || detail.includes("already") ||
    detail.includes("exists")
  ) {
    return null;
  }
  console.error("workspace-employees account", response.status, detail.slice(0, 200));
  throw new RequestError(
    "The invitation was saved, but the employee account could not be created. " +
      "Try Reset temporary password in a minute.",
    502,
  );
}

/// Each employee's name from their own profile, keyed by invited email.
/// Employees without a name (or not yet signed up) show as their email.
async function employeeNames(owner: string) {
  const members: { email: string; employee_id: string | null }[] =
    await database(
      query("workspace_employees", { owner_id: owner }, "&select=email,employee_id"),
    );
  const ids = members.map((m) => m.employee_id).filter((id): id is string =>
    typeof id === "string" && uuid.test(id)
  );
  const profiles: { user_id: string; display_name: string | null }[] = ids
      .length
    ? await database(
      `profiles?user_id=in.(${ids.join(",")})&select=user_id,display_name`,
    )
    : [];
  const names: Record<string, string> = {};
  for (const member of members) {
    const name = profiles.find((p) => p.user_id === member.employee_id)
      ?.display_name?.trim();
    names[member.email] = name || member.email;
  }
  return names;
}

function sheetApi(sheet: string, token: string) {
  type TabProperties = {
    title: string;
    sheetId: number;
    gridProperties?: { columnCount: number };
  };
  const root = `https://sheets.googleapis.com/v4/spreadsheets/${
    encodeURIComponent(sheet)
  }`;
  async function request(path: string, method = "GET", body?: unknown) {
    let reply: Response;
    try {
      reply = await fetch(root + path, {
        method,
        headers: {
          Authorization: `Bearer ${token}`,
          "Content-Type": "application/json",
          "Cache-Control": "no-cache",
        },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
        signal: AbortSignal.timeout(15000),
      });
    } catch (error) {
      console.error("workspace-employees sheets network", String(error).slice(0, 200));
      throw new RequestError(
        "Google Sheets did not respond. Try again in a moment.",
        503,
      );
    }
    if (!reply.ok) {
      // Google's own reason (e.g. a missing tab or "insufficient permissions")
      // goes to the logs; the person gets a plain message.
      const detail = await reply.text().catch(() => "");
      console.error(
        "workspace-employees sheets",
        reply.status,
        new URL(root + path).pathname.split("/").slice(-1)[0].slice(0, 60),
        detail.slice(0, 300),
      );
      throw new RequestError(
        "Google Sheets could not complete the request.",
        502,
      );
    }
    return await reply.json();
  }
  let metadata: Promise<Map<string, TabProperties>> | undefined;
  function sheetTabs() {
    return metadata ??= request(
      "?fields=sheets.properties(sheetId,title,gridProperties(columnCount))",
    ).then((result) =>
      new Map<string, TabProperties>(
        result.sheets.map(({ properties }: { properties: TabProperties }) => [
          properties.title,
          properties,
        ]),
      )
    );
  }
  return {
    request,
    async read(...ranges: string[]): Promise<Row[][]> {
      const params = new URLSearchParams({
        valueRenderOption: "UNFORMATTED_VALUE",
      });
      ranges.forEach((range) => params.append("ranges", range));
      const reply = await request(`/values:batchGet?${params}`);
      return reply.valueRanges.map((range: { values?: Row[] }) =>
        range.values ?? []
      );
    },
    append(range: string, row: Row) {
      return request(
        `/values/${
          encodeURIComponent(range)
        }:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS`,
        "POST",
        { values: [row] },
      );
    },
    update(data: { range: string; values: Row[] }[]) {
      return request("/values:batchUpdate", "POST", {
        valueInputOption: "RAW",
        data,
      });
    },
    async prepareOccupancyTabs() {
      const tabs = await sheetTabs();
      const requiredColumns = [
        {
          title: "Tenants",
          count: 16,
          range: "Tenants!O1:P1",
          headers: ["customer_id", "room_history"],
        },
        {
          title: "Bookings",
          count: 15,
          range: "Bookings!O1",
          headers: ["customer_id"],
        },
      ];
      const expansions = [];
      for (const required of requiredColumns) {
        const tab = tabs.get(required.title);
        const count = tab?.gridProperties?.columnCount;
        if (!tab || count === undefined) {
          throw new RequestError("A required Sheet tab is missing.", 502);
        }
        if (count < required.count) {
          expansions.push({
            appendDimension: {
              sheetId: tab.sheetId,
              dimension: "COLUMNS",
              length: required.count - count,
            },
          });
        }
      }
      if (expansions.length > 0) {
        await request(":batchUpdate", "POST", { requests: expansions });
      }
      const headers = await this.read(
        ...requiredColumns.map((required) => required.range),
      );
      const updates = requiredColumns.flatMap((required, index) =>
        required.headers.every((header, col) =>
          headers[index][0]?.[col] === header
        )
          ? []
          : [{ range: required.range, values: [required.headers] }]
      );
      if (updates.length > 0) await this.update(updates);
    },
    async addCheckedInTenant(
      tenant: Row,
      bedIndex: number,
      bookingIndex: number,
    ) {
      const tabs = await sheetTabs();
      for (const tab of ["Tenants", "Beds", "Bookings"]) {
        if (!tabs.has(tab)) {
          throw new RequestError("A required Sheet tab is missing.", 502);
        }
      }
      const cells = (values: Row) => ({
        values: Array.from(values, (value) => ({
          userEnteredValue: typeof value === "number"
            ? { numberValue: value }
            : typeof value === "boolean"
            ? { boolValue: value }
            : { stringValue: String(value ?? "") },
        })),
      });
      const update = (
        tab: string,
        row: number,
        column: number,
        value: string,
      ) => ({
        updateCells: {
          start: {
            sheetId: tabs.get(tab)?.sheetId,
            rowIndex: row,
            columnIndex: column,
          },
          rows: [cells([value])],
          fields: "userEnteredValue",
        },
      });
      return request(":batchUpdate", "POST", {
        requests: [
          {
            appendCells: {
              sheetId: tabs.get("Tenants")?.sheetId,
              rows: [cells(tenant)],
              fields: "userEnteredValue",
            },
          },
          update("Beds", bedIndex + 1, 3, "OCCUPIED"),
          update("Bookings", bookingIndex + 1, 12, "checkedIn"),
        ],
      });
    },
  };
}
type Sheet = ReturnType<typeof sheetApi>;
const rows = (values: Row[]) => values.filter((row) => row[0]);
const find = (values: Row[], id: unknown) =>
  values.findIndex((row) => row[0] && String(row[0]) === String(id ?? ""));
const active = (row: Row) => String(row[10] ?? true).toLowerCase() === "true";
const dubaiDay = () =>
  new Date(Date.now() + 4 * 3600000).toISOString().slice(0, 10);

async function workspaceData(sheet: Sheet, granted: string[]) {
  const occupancy = granted.includes("occupancy") ||
    granted.includes("bookings");
  const collect = granted.includes("collect_rent");
  const editTenants = granted.includes("edit_tenants");
  const expenses = granted.includes("expenses");
  const [buildings, rooms, beds, tenants] = occupancy
    ? await sheet.read(
      "Buildings!A2:B",
      "Rooms!A2:C",
      "Beds!A2:D",
      "Tenants!A2:L",
    )
    : [
      ...(expenses
        ? await sheet.read("Buildings!A2:B", "Rooms!A2:C")
        : [[], []]),
      [],
      collect || editTenants ? (await sheet.read("Tenants!A2:L"))[0] : [],
    ];
  const result: Input = {
    permissions: granted,
    buildings: rows(buildings).map(([id, name]) => ({ id, name })),
    rooms: rows(rooms).map(([id, building, name]) => ({ id, building, name })),
    beds: rows(beds).map(([id, room, type, status]) => ({
      id,
      room,
      type,
      status,
    })),
    tenants: rows(tenants).filter(active).map((row) => ({
      id: row[0],
      name: row[1],
      ...(occupancy ? { room: row[4], bed: row[5] } : {}),
      ...(editTenants ? { phone: row[2] ?? "" } : {}),
    })),
  };
  if (expenses) {
    const [expenseRows] = await sheet.read("Expenses!A2:F");
    // Newest last in the Sheet; the latest 100 are enough for the employee.
    result.expenses = rows(expenseRows).slice(-100).map((row) => ({
      id: row[0],
      room: row[1],
      type: row[2],
      amount: row[3],
      date: String(row[4] ?? "").slice(0, 10),
      description: row[5] ?? "",
    }));
    result.expense_types = expenseTypes;
  }
  if (occupancy) {
    const [bookings] = await sheet.read("Bookings!A2:N");
    const reserved = rows(bookings).filter((row) => row[12] === "reserved");
    result.reserved_beds = reserved.map((row) => row[5]);
    if (granted.includes("bookings")) {
      result.bookings = reserved.map((row) => ({
        id: row[0],
        name: row[1],
        bed: row[5],
        date: row[6],
      }));
    }
  }
  if (granted.includes("payment_history")) {
    const [payments, allTenants, bookings] = await sheet.read(
      "Payments!A2:G",
      "Tenants!A2:B",
      "Bookings!A2:B",
    );
    const names = new Map(
      [...rows(bookings), ...rows(allTenants)].map(
        (row) => [String(row[0]), row[1]],
      ),
    );
    result.payments = rows(payments).map((row) => ({
      ...payment(row),
      tenant_name: names.get(String(row[1])),
    }));
  }
  return result;
}
function payment(row: Row) {
  return {
    id: row[0],
    tenant: row[1],
    amount: row[2],
    month: row[3],
    date: row[4],
    label: row[6] ?? "",
  };
}
function validateDate(value: unknown, pattern: RegExp): string {
  if (typeof value !== "string" || !pattern.test(value)) {
    throw new RequestError("Enter a valid date.");
  }
  if (pattern === datePattern) {
    const date = new Date(`${value}T00:00:00Z`);
    if (!Number.isFinite(+date) || date.toISOString().slice(0, 10) !== value) {
      throw new RequestError("Enter a valid date.");
    }
  }
  return value;
}
function field(value: unknown, label: string, max = 128): string {
  if (typeof value !== "string" || !value.trim() || value.trim().length > max) {
    throw new RequestError(`Enter a valid ${label}.`);
  }
  return value.trim();
}

Deno.serve(async (request: Request) => {
  const origin = new URL(
    Deno.env.get("APP_URL") || "https://bedspace.thepercentagecompany.com",
  ).origin;
  const headers = {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Headers":
      "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
  };
  const reply = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers });
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") {
    return reply({ error: "Method not allowed." }, 405);
  }
  try {
    const auth = await fetch(`${required("SUPABASE_URL")}/auth/v1/user`, {
      headers: {
        apikey: required("SUPABASE_ANON_KEY"),
        Authorization: request.headers.get("authorization") || "",
      },
      signal: AbortSignal.timeout(10000),
    });
    if (!auth.ok) throw new RequestError("Sign in to continue.", 401);
    const user = await auth.json();
    if (!user.email_confirmed_at || !user.email) {
      throw new RequestError("Verify your email to continue.", 403);
    }
    const email = String(user.email).toLowerCase();
    const input: Input = await request.json();
    const action = input.action;
    const own = (table: string, filters: Record<string, string> = {}) =>
      query(table, { owner_id: user.id, ...filters });
    const mustChangePassword = user.app_metadata?.must_change_password === true;
    if (action === "set_password") {
      // An employee replaces the temporary password the owner gave them.
      const password = typeof input.password === "string" ? input.password : "";
      if (password.length < 8 || password.length > 72) {
        throw new RequestError("Use 8 to 72 characters for your password.");
      }
      const [membership] = await database(
        query("workspace_employees", { email }, "&temp_password=not.is.null&select=temp_password"),
      );
      if (membership?.temp_password === password) {
        throw new RequestError("Choose a new password, not the temporary one.");
      }
      const updated = await authAdmin(`users/${encodeURIComponent(user.id)}`, {
        method: "PUT",
        body: JSON.stringify({
          password,
          app_metadata: { ...user.app_metadata, must_change_password: false },
        }),
      });
      if (!updated.ok) {
        const detail = (await updated.text().catch(() => "")).toLowerCase();
        throw new RequestError(
          detail.includes("weak") || detail.includes("password")
            ? "That password is too easy to guess. Try a longer one."
            : "Could not save your password. Try again.",
          updated.status === 422 ? 400 : 502,
        );
      }
      // The temporary password is no longer valid; stop showing it.
      await change(query("workspace_employees", { email }), "PATCH", {
        temp_password: null,
      });
      return reply({ ok: true });
    }
    if (mustChangePassword) {
      throw new RequestError(
        "Choose your own password before opening a workspace.",
        428,
      );
    }
    if (action === "members") {
      return reply({
        members: await database(own("workspace_employees")),
        activity: await database(
          query(
            "workspace_employee_activity",
            { owner_id: user.id },
            "&completed_at=not.is.null&order=completed_at.desc&limit=50",
          ),
        ),
        ...await sheetStatus(user.id),
        names: await employeeNames(user.id),
      });
    }
    if (action === "attribution") {
      // Which employee recorded each payment, booking and tenant change, for
      // the owner's chips and receipts. Removed employees keep their email.
      return reply({
        names: await employeeNames(user.id),
        activity: await database(
          query(
            "workspace_employee_activity",
            { owner_id: user.id },
            "&completed_at=not.is.null&select=operation_id,employee_email,action,details,completed_at" +
              "&order=completed_at.desc&limit=5000",
          ),
        ),
      });
    }
    if (action === "sheet_privacy") {
      return reply((await sheetPrivacy(user.id)).result);
    }
    if (action === "make_private") {
      // Removes every direct share of the spreadsheet and its folder, so only
      // the owner (and Bedspace on their behalf) can open them.
      const { token, files, result } = await sheetPrivacy(user.id);
      const failed: string[] = [];
      for (const [index, file] of result.files.entries()) {
        for (const share of file.shared) {
          const removed = await fetch(
            `https://www.googleapis.com/drive/v3/files/${
              encodeURIComponent(files[index].id)
            }/permissions/${encodeURIComponent(share.id)}?supportsAllDrives=true`,
            {
              method: "DELETE",
              headers: { Authorization: `Bearer ${token}` },
              signal: AbortSignal.timeout(15000),
            },
          );
          if (!removed.ok && removed.status !== 404) failed.push(share.who);
        }
      }
      const after = (await sheetPrivacy(user.id)).result;
      return reply({ ...after, failed });
    }
    if (action === "connect") {
      // "Check access": confirms employees can open the owner's spreadsheet
      // right now, using the owner's current Google connection. Older app
      // versions also send a refresh token; keep it as the fallback copy.
      if (input.refresh_token !== undefined) {
        const binding = await storage(user.id);
        const refresh = field(input.refresh_token, "Google connection", 4096);
        await googleToken(refresh, binding.google_email);
        await change(
          "workspace_employee_connections?on_conflict=owner_id",
          "POST",
          {
            owner_id: user.id,
            spreadsheet_id: binding.spreadsheet_id,
            google_email: binding.google_email,
            encrypted_refresh_token: await encrypt(refresh, user.id),
          },
          "resolution=merge-duplicates,return=minimal",
        );
      }
      const { binding, token } = await ownerSheet(user.id);
      const sheet = await sheetApi(binding.spreadsheet_id, token).request(
        "?fields=spreadsheetId,properties.title",
      );
      return reply({
        ...await sheetStatus(user.id),
        verified: true,
        title: sheet?.properties?.title ?? "",
      });
    }
    if (action === "reset_password") {
      // New temporary password for an employee account this owner created.
      if (typeof input.id !== "string" || !uuid.test(input.id)) {
        throw new RequestError("Invalid employee.");
      }
      const [member] = await database(own("workspace_employees", { id: input.id }));
      if (!member) throw new RequestError("This employee no longer has access.", 404);
      let accountId = member.account_id as string | null;
      let password: string | null = null;
      if (!member.account_created || !accountId) {
        // The account was never created (or creation failed): try again.
        const account = await createEmployeeAccount(member.email, user.id, "");
        if (!account) {
          throw new RequestError(
            "This person already had a Bedspace account, so they use their own " +
              "password. They can reset it from the sign-in page.",
            409,
          );
        }
        accountId = account.accountId;
        password = account.password;
      } else {
        const current = await authAdmin(`users/${encodeURIComponent(accountId)}`);
        const existing = current.ok ? await current.json() : null;
        // Never reset the password of an account someone else created.
        if (existing?.app_metadata?.invited_by !== user.id) {
          throw new RequestError(
            "Only the owner who created this account can reset its password.",
            403,
          );
        }
        password = temporaryPassword();
        const updated = await authAdmin(`users/${encodeURIComponent(accountId)}`, {
          method: "PUT",
          body: JSON.stringify({
            password,
            app_metadata: { ...existing.app_metadata, must_change_password: true },
          }),
        });
        if (!updated.ok) {
          throw new RequestError("Could not reset the password. Try again.", 502);
        }
      }
      await change(own("workspace_employees", { id: input.id }), "PATCH", {
        temp_password: password,
        account_id: accountId || null,
        account_created: true,
      });
      return reply({ temp_password: password });
    }
    if (action === "invite" || action === "update" || action === "remove") {
      if (action === "remove" || action === "update") {
        if (typeof input.id !== "string" || !uuid.test(input.id)) {
          throw new RequestError("Invalid employee.");
        }
      }
      if (action === "remove") {
        await change(
          own("workspace_employees", { id: String(input.id) }),
          "DELETE",
        );
        return reply({});
      }
      // An invitation only needs a workspace spreadsheet to exist. Employees
      // read it through the owner's current Google connection.
      if (action === "invite") await storage(user.id);
      const selected = input.permissions;
      if (
        !Array.isArray(selected) || !selected.length ||
        selected.some((p) => !permissions.includes(p)) ||
        (selected.includes("void_payments") &&
          !selected.includes("payment_history"))
      ) {
        throw new RequestError("Choose at least one valid permission.");
      }
      if (action === "update") {
        const updated = await change(
          own("workspace_employees", { id: String(input.id) }),
          "PATCH",
          { permissions: [...new Set(selected)] },
          "return=representation",
        );
        if (!updated?.length) {
          throw new RequestError("This employee no longer has access.", 404);
        }
      } else {
        const recipient = field(input.email, "employee email", 254)
          .toLowerCase();
        if (
          !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recipient) || recipient === email
        ) {
          throw new RequestError("Enter a different, valid employee email.");
        }
        const name = typeof input.name === "string"
          ? input.name.trim().slice(0, 80)
          : "";
        const added = await change(
          "workspace_employees?on_conflict=owner_id,email",
          "POST",
          {
            owner_id: user.id,
            email: recipient,
            permissions: [...new Set(selected)],
          },
          "resolution=ignore-duplicates,return=representation",
        );
        if (!added?.length) {
          throw new RequestError(
            "This employee already has an invitation.",
            409,
          );
        }
        const account = await createEmployeeAccount(recipient, user.id, name);
        if (account) {
          await change(own("workspace_employees", { id: String(added[0].id) }), "PATCH", {
            temp_password: account.password,
            account_id: account.accountId || null,
            account_created: true,
          });
        }
        return reply({
          temp_password: account?.password ?? null,
          existing_account: account === null,
        });
      }
      return reply({});
    }

    if (action === "workspaces" || action === "accept") {
      // Only what the list needs: never the temporary password column.
      const columns = "&select=id,owner_id,employee_id,permissions";
      const enrolled = await database(
        query("workspace_employees", { employee_id: user.id, email }, columns),
      );
      const pending = await database(
        query("workspace_employees", { email }, "&employee_id=is.null" + columns),
      );
      if (action === "accept") {
        const member = pending.find((row: Input) => row.id === input.id);
        if (!member) {
          throw new RequestError(
            "This invitation is no longer available.",
            404,
          );
        }
        const accepted = await change(
          query(
            "workspace_employees",
            { id: String(member.id), email },
            "&employee_id=is.null",
          ),
          "PATCH",
          { employee_id: user.id },
        );
        if (!accepted?.length) {
          throw new RequestError(
            "This invitation is no longer available.",
            404,
          );
        }
        return reply({});
      }
      const workspaces = await Promise.all(
        [...enrolled, ...pending].map(async (member) => {
          const [profile] = await database(
            query(
              "profiles",
              { user_id: member.owner_id },
              "&select=business_name,display_name",
            ),
          );
          return {
            id: member.id,
            name: profile?.business_name || profile?.display_name ||
              "Bedspace workspace",
            permissions: member.permissions,
            pending: !member.employee_id,
          };
        }),
      );
      return reply({ workspaces });
    }

    if (typeof input.workspace !== "string" || !uuid.test(input.workspace)) {
      throw new RequestError("Select a workspace.");
    }
    const [member] = await database(
      query("workspace_employees", {
        id: input.workspace,
        employee_id: user.id,
        email,
      }),
    );
    if (!member) {
      throw new RequestError(
        "You no longer have access to this workspace.",
        403,
      );
    }
    const needs: Record<string, string> = {
      rent_due: "collect_rent",
      collect: "collect_rent",
      void_payment: "void_payments",
      book: "bookings",
      check_in: "bookings",
      check_out: "bookings",
      assign_bed: "bookings",
      edit_tenant: "edit_tenants",
      add_expense: "expenses",
    };
    if (
      action !== "data" &&
      (typeof action !== "string" || !Object.hasOwn(needs, action) ||
        !member.permissions.includes(needs[action]))
    ) {
      throw new RequestError(
        "You do not have permission for that action.",
        403,
      );
    }
    const { binding, token } = await ownerSheet(member.owner_id);
    const sheet = sheetApi(binding.spreadsheet_id, token);
    if (action === "data") {
      const [profile] = await database(
        query("profiles", { user_id: member.owner_id }, "&select=currency"),
      ).catch(() => []);
      return reply({
        ...await workspaceData(sheet, member.permissions),
        // The owner's currency, so amounts read the same for the whole team.
        currency: /^[A-Z]{3}$/.test(profile?.currency ?? "")
          ? profile.currency
          : "AED",
      });
    }
    if (action === "rent_due") {
      const month = validateDate(input.month, monthPattern);
      const [tenants, payments] = await sheet.read(
        "Tenants!A2:L",
        "Payments!A2:G",
      );
      const tenant = tenants[find(tenants, input.tenant)];
      if (!tenant || !active(tenant)) {
        throw new RequestError("This tenant is no longer active.", 409);
      }
      const rent = Number(tenant[6]) || 0;
      const paid = rows(payments).filter((row) =>
        // Labelled rows (column G) are extras such as parking, not rent.
        String(row[1]) === String(tenant[0]) && row[3] === month &&
        !String(row[6] ?? "").trim()
      )
        .reduce((sum, row) => sum + (Number(row[2]) || 0), 0);
      return reply({
        rent,
        paid,
        due: Math.max(0, Math.round((rent - paid) * 100) / 100),
      });
    }
    return reply(await perform(sheet, member, email, String(action), input));
  } catch (error) {
    if (error instanceof RequestError) {
      return reply({ error: error.message }, error.status);
    }
    // Unexpected: keep the real cause in the function logs, and give the
    // person a short reference (no data, no secrets) to report.
    const reference = `EMP-${Date.now().toString(36).toUpperCase()}`;
    console.error(
      "workspace-employees unexpected",
      reference,
      (error as Error)?.name,
      String((error as Error)?.message ?? error).slice(0, 300),
      (error as Error)?.stack?.split("\n").slice(0, 4).join(" | "),
    );
    return reply({
        error: "The employee request could not be completed. Please try " +
          `again. Reference: ${reference}`,
      }, 502);
  }
});

/// A recorded payment's reference and who collected it, for the receipt.
async function receipt(owner: string, email: string, operation: string) {
  const names = await employeeNames(owner).catch(() => ({} as Record<string, string>));
  return { receipt: operation, collected_by: names[email] || email };
}

async function perform(
  sheet: Sheet,
  member: { owner_id: string },
  email: string,
  action: string,
  input: Input,
) {
  const operation = field(input.operation, "request ID");
  if (!uuid.test(operation)) throw new RequestError("Invalid request ID.");
  const owner = member.owner_id;
  const lock = crypto.randomUUID();
  if (
    !await change("rpc/acquire_employee_write_lock", "POST", {
      workspace_owner: owner,
      operation: lock,
    })
  ) {
    throw new RequestError(
      "Another employee change is being saved. Try again shortly.",
      429,
    );
  }
  const audit = query("workspace_employee_activity", {
    owner_id: owner,
    operation_id: operation,
  });
  try {
    const details: Input = {};
    for (
      const name of [
        "tenant",
        "payment",
        "month",
        "amount",
        "date",
        "name",
        "phone",
        "bed",
        "booking",
        "reason",
        "room",
        "type",
        "description",
      ]
    ) {
      if (input[name] !== undefined) {
        if (typeof input[name] === "number") details[name] = input[name];
        else details[name] = field(input[name], name, 400);
      }
    }
    const [previous] = await database(audit);
    if (previous) {
      if (
        previous.employee_email !== email || previous.action !== action ||
        Object.keys(details).length !==
          Object.keys(previous.details).filter((key) => key !== "original")
            .length ||
        Object.entries(details).some(([name, value]) =>
          previous.details[name] !== value
        )
      ) {
        throw new RequestError(
          "This request ID has already been used. Refresh before trying again.",
          409,
        );
      }
      if (previous.completed_at) {
        return action === "collect" ? await receipt(member.owner_id, email, operation) : {};
      }
    } else {
      await change("workspace_employee_activity", "POST", {
        owner_id: owner,
        operation_id: operation,
        employee_email: email,
        action,
        details,
      });
    }
    if (action === "collect") {
      const amount = Number(details.amount);
      if (
        !Number.isFinite(amount) || amount <= 0 || amount > 1000000 ||
        Math.abs(amount * 100 - Math.round(amount * 100)) > 0.000001
      ) {
        throw new RequestError(
          "Enter a valid payment amount with up to two decimal places.",
        );
      }
      const month = validateDate(details.month, monthPattern);
      const date = validateDate(details.date, datePattern);
      if (date > dubaiDay()) {
        throw new RequestError("Payment date cannot be in the future.");
      }
      const [tenants, payments] = await sheet.read(
        "Tenants!A2:L",
        "Payments!A2:E",
      );
      if (find(payments, operation) < 0) {
        const tenant = tenants[find(tenants, details.tenant)];
        if (!tenant || !active(tenant)) {
          throw new RequestError("This tenant is no longer active.", 409);
        }
        await sheet.append("Payments!A:E", [
          operation,
          tenant[0],
          amount,
          month,
          date,
        ]);
      }
    } else if (action === "void_payment") {
      field(details.reason, "reason for voiding", 400);
      const paymentId = field(details.payment, "payment ID");
      const [payments] = await sheet.read("Payments!A2:E");
      const index = find(payments, paymentId);
      if (index < 0 && !previous?.details?.original) {
        throw new RequestError("This payment is no longer in Sheets.", 404);
      }
      if (index >= 0) {
        const [id, tenant, amount, month, date] = payments[index];
        await change(audit, "PATCH", {
          details: {
            ...details,
            original: { id, tenant, amount, month, date },
          },
        });
        await sheet.request(
          `/values/Payments!A${index + 2}:G${index + 2}:clear`,
          "POST",
          {},
        );
      }
    } else if (action === "edit_tenant") {
      const tenantId = field(details.tenant, "tenant");
      const name = field(details.name, "tenant name", 100);
      const phone = field(details.phone, "phone number", 32);
      if (!phonePattern.test(phone)) {
        throw new RequestError("Enter a valid phone number.");
      }
      const [tenants] = await sheet.read("Tenants!A2:C");
      const index = find(tenants, tenantId);
      if (index < 0) {
        throw new RequestError("This tenant could not be found.", 404);
      }
      const [, oldName, oldPhone] = tenants[index];
      // Keep the values before the edit, so the owner can see what changed.
      // A retry after a partial run keeps the first original.
      if (!previous?.details?.original) {
        await change(audit, "PATCH", {
          details: {
            ...details,
            original: { name: oldName ?? "", phone: oldPhone ?? "" },
          },
        });
      }
      await sheet.update([{
        range: `Tenants!B${index + 2}:C${index + 2}`,
        values: [[name, phone]],
      }]);
    } else if (action === "add_expense") {
      const amount = Number(details.amount);
      if (
        !Number.isFinite(amount) || amount <= 0 || amount > 1000000 ||
        Math.abs(amount * 100 - Math.round(amount * 100)) > 0.000001
      ) {
        throw new RequestError(
          "Enter a valid expense amount with up to two decimal places.",
        );
      }
      const type = field(details.type, "expense type", 20).toUpperCase();
      if (!expenseTypes.includes(type)) {
        throw new RequestError("Choose a valid expense type.");
      }
      const date = validateDate(details.date, datePattern);
      if (date > dubaiDay()) {
        throw new RequestError("Expense date cannot be in the future.");
      }
      const roomId = field(details.room, "room");
      const [rooms, expenses] = await sheet.read("Rooms!A2:A", "Expenses!A2:A");
      if (find(rooms, roomId) < 0) {
        throw new RequestError("This room could not be found.", 404);
      }
      // The request ID is the expense ID, so a retry never adds it twice.
      if (find(expenses, operation) < 0) {
        await sheet.append("Expenses!A:G", [
          operation,
          roomId,
          type,
          String(amount),
          date,
          typeof details.description === "string" ? details.description : "",
          "",
        ]);
      }
    } else {
      await updateOccupancy(sheet, action, operation, details);
    }
    await change(audit, "PATCH", { completed_at: new Date().toISOString() });
    return action === "collect" ? await receipt(member.owner_id, email, operation) : {};
  } finally {
    await change(
      query("workspace_employee_write_locks", {
        owner_id: owner,
        operation_id: lock,
      }),
      "DELETE",
    );
  }
}

type RoomAssignment = {
  building_id: string;
  room_id: string;
  bed_id: string;
  building_name?: string;
  room_name?: string;
  bed_name?: string;
  started_on: string;
  dates_estimated?: boolean;
};

const roomTypeLabels: Record<string, string> = {
  partition: "Partition",
  studio: "Studio",
  wholeRoom: "Whole room",
  flat: "Flat",
};

function recordRoomAssignment(
  buildings: Row[],
  rooms: Row[],
  beds: Row[],
  [buildingId, roomId, bedId]: Row,
  startedOn: string,
  datesEstimated = false,
): RoomAssignment {
  const building = buildings[find(buildings, buildingId)];
  const room = rooms[find(rooms, roomId)];
  const bed = beds[find(beds, bedId)];
  const parent = room?.[10] ? rooms[find(rooms, room[10])] : undefined;
  const roomLabel = (value: Row, parentRoom?: Row) => {
    const type = roomTypeLabels[String(value[13])] ??
      (value[10] && parentRoom?.[13] !== "flat" ? "Subroom" : "Room");
    return `${type} ${value[2]}`;
  };
  const roomName = room
    ? (parent ? `${roomLabel(parent)} / ${roomLabel(room, parent)}` : roomLabel(room))
    : undefined;
  let bedName = roomTypeLabels[String(room?.[13])];
  if (!bedName && bed) {
    const isLower = String(bed[2]).toUpperCase() === "LOWER";
    const sameType = beds.filter((value) =>
      value[0] && value[1] === bed[1] && value[2] === bed[2]
    );
    bedName = `${isLower ? "Lower" : "Upper"} bed ${sameType.indexOf(bed) + 1}`;
  }
  return {
    building_id: String(buildingId ?? ""),
    room_id: String(roomId ?? ""),
    bed_id: String(bedId ?? ""),
    building_name: building ? String(building[1] ?? "") : undefined,
    room_name: roomName,
    bed_name: bedName,
    started_on: startedOn,
    ...(datesEstimated ? { dates_estimated: true } : {}),
  };
}

function readRoomAssignments(row: Row): RoomAssignment[] {
  try {
    const assignments = JSON.parse(String(row[15] ?? "[]"));
    if (Array.isArray(assignments)) {
      return assignments.filter((entry): entry is RoomAssignment =>
        typeof entry === "object" && entry !== null &&
        datePattern.test(entry.started_on)
      );
    }
  } catch {
    // An older or manually edited Sheet can have an empty or malformed cell.
  }
  return [];
}

async function updateOccupancy(
  sheet: Sheet,
  action: string,
  operation: string,
  details: Input,
) {
  await sheet.prepareOccupancyTabs();
  const [rooms, beds, tenants, bookings, buildings] = await sheet.read(
    "Rooms!A2:N",
    "Beds!A2:D",
    "Tenants!A2:P",
    "Bookings!A2:O",
    "Buildings!A2:B",
  );
  const bookingIndex = find(bookings, details.booking);
  const booking = bookings[bookingIndex];
  const tenantIndex = find(tenants, details.tenant);
  const tenant = tenants[tenantIndex];

  function historyWithCurrentAssignment(row: Row) {
    const assignments = readRoomAssignments(row);
    const current = assignments.at(-1);
    if (
      current?.building_id !== String(row[3]) ||
      current?.room_id !== String(row[4]) ||
      current?.bed_id !== String(row[5])
    ) {
      const joined = String(row[8] ?? "");
      assignments.push(recordRoomAssignment(
        buildings,
        rooms,
        beds,
        row.slice(3, 6),
        current?.started_on ?? (datePattern.test(joined) ? joined : dubaiDay()),
        true,
      ));
    }
    return assignments;
  }

  function vacantBed(id: unknown, bookingId?: unknown, tenantId?: unknown) {
    const index = find(beds, id);
    const bed = beds[index];
    const room = bed && rooms[find(rooms, bed[1])];
    const parent = room?.[10] ? rooms[find(rooms, room[10])] : undefined;
    const unavailable = (row: Row) =>
      ["false", "0"].includes(String(row[11]).toLowerCase());
    if (
      !bed || !room || unavailable(room) ||
      (room[10] && (!parent || unavailable(parent))) ||
      bookings.some((row) =>
        row[0] !== bookingId && row[5] === bed[0] && row[12] === "reserved"
      ) ||
      tenants.some((row) =>
        row[0] && row[0] !== tenantId && active(row) && row[5] === bed[0]
      ) ||
      (String(bed[3]).toUpperCase() === "OCCUPIED" &&
        !tenants.some((row) =>
          row[0] === tenantId && active(row) && row[5] === bed[0]
        ))
    ) {
      throw new RequestError("That bed is no longer available.", 409);
    }
    return { index, bed, room };
  }
  if (action === "book") {
    if (find(bookings, operation) >= 0) return;
    const { bed, room } = vacantBed(details.bed);
    const name = field(details.name, "tenant name", 150);
    const phone = field(details.phone, "phone number", 40);
    const date = validateDate(details.date, datePattern);
    if (date < dubaiDay()) {
      throw new RequestError("Choose a move-in date from today onward.");
    }
    const rent =
      Number(String(bed[2]).toUpperCase() === "UPPER" ? room[7] : room[6]) ||
      Number(room[9]);
    if (!Number.isFinite(rent) || rent <= 0) {
      throw new RequestError("The owner needs to set the rent for this bed.");
    }
    await sheet.append("Bookings!A:O", [
      operation,
      name,
      phone,
      room[1],
      room[0],
      bed[0],
      date,
      rent,
      0,
      0,
      dubaiDay(),
      1,
      "reserved",
      0,
      operation,
    ]);
  } else if (action === "check_in") {
    if (
      !booking || (booking[12] !== "reserved" && booking[12] !== "checkedIn")
    ) {
      throw new RequestError("This booking is no longer reserved.", 409);
    }
    if (booking[12] === "checkedIn") return;
    if (String(booking[6]) > dubaiDay()) {
      throw new RequestError("Check-in is available from the move-in date.");
    }
    const { index } = vacantBed(booking[5], booking[0], booking[0]);
    if (find(tenants, booking[0]) < 0) {
      const assignment = recordRoomAssignment(
        buildings,
        rooms,
        beds,
        booking.slice(3, 6),
        String(booking[6]),
      );
      await sheet.addCheckedInTenant(
        [
          ...booking.slice(0, 6),
          booking[7],
          booking[8],
          booking[6],
          booking[11],
          "TRUE",
          "",
          0,
          "[]",
          booking[14] || booking[0],
          JSON.stringify([assignment]),
        ],
        index,
        bookingIndex,
      );
      return;
    }
    await sheet.update([
      { range: `Beds!D${index + 2}`, values: [["OCCUPIED"]] },
      { range: `Bookings!M${bookingIndex + 2}`, values: [["checkedIn"]] },
    ]);
  } else if (action === "check_out") {
    if (!tenant) throw new RequestError("This tenant could not be found.", 404);
    if (!active(tenant)) return;
    const checkout = details.date === undefined
      ? dubaiDay()
      : validateDate(details.date, datePattern);
    if (checkout > dubaiDay()) {
      throw new RequestError("Check-out date cannot be in the future.");
    }
    const index = find(beds, tenant[5]);
    const stillOccupied = tenants.some((row) =>
      row[0] && row[0] !== tenant[0] && row[5] === tenant[5] && active(row)
    );
    await sheet.update([
      {
        range: `Tenants!K${tenantIndex + 2}:L${tenantIndex + 2}`,
        values: [["FALSE", checkout]],
      },
      {
        range: `Tenants!P${tenantIndex + 2}`,
        values: [[JSON.stringify(historyWithCurrentAssignment(tenant))]],
      },
      ...(index >= 0 && !stillOccupied
        ? [{ range: `Beds!D${index + 2}`, values: [["VACANT"]] }]
        : []),
    ]);
  } else if (action === "assign_bed") {
    if (!tenant || !active(tenant)) {
      throw new RequestError("This tenant is no longer active.", 409);
    }
    if (tenant[5] === details.bed) return;
    const { index, bed, room } = vacantBed(details.bed);
    const oldIndex = find(beds, tenant[5]);
    const assignments = historyWithCurrentAssignment(tenant);
    const lastDate = assignments.at(-1)!.started_on;
    const today = dubaiDay();
    assignments.push(recordRoomAssignment(
      buildings,
      rooms,
      beds,
      [room[1], room[0], bed[0]],
      lastDate > today ? lastDate : today,
    ));
    const stillOccupied = tenants.some((row) =>
      row[0] && row[0] !== tenant[0] && row[5] === tenant[5] && active(row)
    );
    await sheet.update([
      {
        range: `Tenants!D${tenantIndex + 2}:F${tenantIndex + 2}`,
        values: [[room[1], room[0], bed[0]]],
      },
      {
        range: `Tenants!P${tenantIndex + 2}`,
        values: [[JSON.stringify(assignments)]],
      },
      { range: `Beds!D${index + 2}`, values: [["OCCUPIED"]] },
      ...(oldIndex >= 0 && !stillOccupied
        ? [{ range: `Beds!D${oldIndex + 2}`, values: [["VACANT"]] }]
        : []),
    ]);
  }
}
