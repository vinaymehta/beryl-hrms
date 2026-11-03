"use client"

import { useState, useSyncExternalStore } from "react"
import {
  AlertTriangleIcon,
  CheckIcon,
  CopyIcon,
  KeyRoundIcon,
  Loader2Icon,
  RefreshCwIcon,
  ShieldOffIcon,
} from "lucide-react"
import { toast } from "sonner"

import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog"
import { Skeleton } from "@/components/ui/skeleton"
import { dateTime, publicApiBase } from "@/features/job-openings/format"
import { useCareersApiKey, useCareersApiKeyActions } from "@/features/job-openings/hooks"
import { relativeTime } from "@/features/recruitment/lib/interview-feedback"
import type { CareersApiKeyCreated } from "@/types/job-openings"

const PLACEHOLDER_KEY = "hrms_careers_YOUR_KEY"

const ENDPOINTS = [
  { method: "GET", path: "/job_openings", note: "The active openings, in the order set in Job Administration." },
  { method: "GET", path: "/job_openings/:slug", note: "One active opening. A paused or unknown slug is 404." },
  {
    method: "POST",
    path: "/job_openings/:slug/applications",
    note: "An application, as multipart form data: name, email, phone and resume, with role_answer, portfolio_url and applicant_ip optional.",
  },
]

const noSubscription = () => () => {}

/**
 * Settings → Careers API: the key the company's careers website sends to read
 * its openings and forward applications. One key per company; only its first
 * characters are kept in the clear, so the full key is shown once, right
 * after it is generated, and never again.
 */
export function CareersApiSettings() {
  const status = useCareersApiKey()
  const { generate, revoke } = useCareersApiKeyActions()
  const [confirming, setConfirming] = useState<"regenerate" | "revoke" | null>(null)
  const [created, setCreated] = useState<CareersApiKeyCreated | null>(null)

  function runGenerate() {
    generate.mutate(undefined, {
      onSuccess: (result) => {
        setConfirming(null)
        setCreated(result)
      },
    })
  }

  function runRevoke() {
    revoke.mutate(undefined, { onSettled: () => setConfirming(null) })
  }

  const key = status.data
  const busy = generate.isPending || revoke.isPending

  return (
    <div className="grid gap-5">
      <Card>
        <CardHeader>
          <CardTitle>Careers API key</CardTitle>
          <CardDescription>
            Your careers website sends this key to list your active openings and to forward applications, which arrive
            in Recruitment as resumes. Keep it on the website&apos;s server — never in code that runs in a browser.
          </CardDescription>
        </CardHeader>

        <CardContent>
          {status.isPending ? (
            <Skeleton className="h-20 w-full rounded-lg" />
          ) : status.isError ? (
            <p className="text-sm text-destructive">Couldn&apos;t load the key&apos;s status.</p>
          ) : !key?.active ? (
            <div className="grid justify-items-center gap-3 rounded-xl border border-dashed p-6 text-center sm:p-8">
              <span className="flex size-12 items-center justify-center rounded-2xl bg-muted text-muted-foreground">
                <KeyRoundIcon className="size-5" />
              </span>
              <p className="text-sm font-medium text-foreground">No key yet</p>
              <p className="max-w-md text-xs text-muted-foreground">
                Until a key is generated, the careers website can&apos;t show your openings or send applications.
              </p>
              <Button
                onClick={runGenerate}
                disabled={busy}
                className="gap-1.5 bg-role-admin text-role-admin-foreground hover:bg-role-admin/90"
              >
                {generate.isPending ? <Loader2Icon className="size-4 animate-spin" /> : <KeyRoundIcon className="size-4" />}
                Generate key
              </Button>
            </div>
          ) : (
            <div className="flex flex-col gap-3 rounded-xl border p-3.5 sm:flex-row sm:items-center sm:justify-between">
              <div className="grid min-w-0 gap-1">
                <div className="flex flex-wrap items-center gap-2">
                  <code className="font-mono text-sm font-medium break-all text-foreground">{key.prefix}…</code>
                  <span className="rounded-full bg-success/10 px-2 py-0.5 text-[11px] font-medium text-success">
                    Active
                  </span>
                </div>
                <p className="text-xs text-muted-foreground">
                  Created {key.createdAt ? dateTime(key.createdAt) : "—"} ·{" "}
                  {key.lastUsedAt ? `Last used ${relativeTime(key.lastUsedAt)}` : "Never used"}
                </p>
              </div>
              <div className="flex shrink-0 flex-wrap items-center gap-2">
                <Button variant="outline" size="sm" onClick={() => setConfirming("regenerate")} disabled={busy} className="gap-1.5">
                  <RefreshCwIcon className="size-3.5" />
                  Regenerate
                </Button>
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => setConfirming("revoke")}
                  disabled={busy}
                  className="gap-1.5 text-muted-foreground hover:text-destructive"
                >
                  <ShieldOffIcon className="size-3.5" />
                  Revoke
                </Button>
              </div>
            </div>
          )}
        </CardContent>
      </Card>

      <ConnectionGuide />

      <Dialog open={confirming !== null} onOpenChange={(open) => !busy && !open && setConfirming(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{confirming === "revoke" ? "Revoke the key?" : "Regenerate the key?"}</DialogTitle>
            <DialogDescription>
              {confirming === "revoke"
                ? "The current key stops working immediately. The careers website can't show openings or send applications until a new key is generated and set on it."
                : "The current key stops working immediately. The website must be updated with the new key."}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <DialogClose render={<Button variant="outline">Cancel</Button>} disabled={busy} />
            <Button
              variant={confirming === "revoke" ? "destructive" : "default"}
              disabled={busy}
              onClick={confirming === "revoke" ? runRevoke : runGenerate}
              className="gap-1.5"
            >
              {busy && <Loader2Icon className="size-4 animate-spin" />}
              {confirming === "revoke" ? "Revoke key" : "Regenerate key"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <NewKeyDialog
        created={created}
        onClose={() => {
          setCreated(null)
          // The mutation's result holds the full key too.
          generate.reset()
        }}
      />
    </div>
  )
}

/** The full key, once. Closing the dialog is the last anyone sees of it. */
function NewKeyDialog({ created, onClose }: { created: CareersApiKeyCreated | null; onClose: () => void }) {
  const [copied, setCopied] = useState(false)

  async function copy(value: string) {
    try {
      await navigator.clipboard.writeText(value)
      setCopied(true)
      toast.success("Key copied.")
    } catch {
      toast.error("Couldn't copy — select the key and copy it by hand.")
    }
  }

  return (
    <Dialog
      open={created !== null}
      onOpenChange={(open) => {
        if (open) return
        setCopied(false)
        onClose()
      }}
    >
      <DialogContent className="sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>Your new careers API key</DialogTitle>
          <DialogDescription>Set it on the careers website&apos;s server as the Bearer token it sends.</DialogDescription>
        </DialogHeader>

        <div className="flex items-start gap-2 rounded-lg border border-warning/30 bg-warning/10 p-3 text-xs text-foreground">
          <AlertTriangleIcon className="mt-0.5 size-4 shrink-0 text-warning" />
          <p>Copy it now — you won&apos;t be able to see it again.</p>
        </div>

        <div className="flex items-center gap-2 rounded-lg border bg-muted/40 p-2.5">
          <code className="min-w-0 flex-1 font-mono text-xs break-all text-foreground select-all">{created?.key}</code>
          <Button
            size="sm"
            variant="outline"
            onClick={() => created && copy(created.key)}
            className="shrink-0 gap-1.5"
          >
            {copied ? <CheckIcon className="size-3.5" /> : <CopyIcon className="size-3.5" />}
            {copied ? "Copied" : "Copy"}
          </Button>
        </div>

        <DialogFooter>
          <DialogClose render={<Button>Done</Button>} />
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

/** What the website's developer needs: where, which endpoints, which header. */
function ConnectionGuide() {
  // The page's own origin when the API shares it — only known in the browser.
  const base = useSyncExternalStore(noSubscription, publicApiBase, () => "")
  const curl = `curl -H "Authorization: Bearer ${PLACEHOLDER_KEY}" ${base}/job_openings`

  return (
    <Card>
      <CardHeader>
        <CardTitle>How to connect your careers website</CardTitle>
        <CardDescription>
          Server to server: every request carries the key, and only ever sees this company&apos;s openings. Responses
          are JSON with snake_case fields, wrapped in <code className="font-mono">data</code>.
        </CardDescription>
      </CardHeader>
      <CardContent className="grid gap-4">
        <GuideRow label="Base URL">
          <code className="font-mono text-xs break-all text-foreground">{base}</code>
        </GuideRow>
        <GuideRow label="Header">
          <code className="font-mono text-xs break-all text-foreground">Authorization: Bearer &lt;your key&gt;</code>
        </GuideRow>
        <GuideRow label="Endpoints">
          <ul className="grid gap-2">
            {ENDPOINTS.map((endpoint) => (
              <li key={`${endpoint.method} ${endpoint.path}`} className="grid gap-0.5">
                <code className="font-mono text-xs break-all text-foreground">
                  <span className="font-semibold text-role-admin">{endpoint.method}</span> {endpoint.path}
                </code>
                <span className="text-xs text-muted-foreground">{endpoint.note}</span>
              </li>
            ))}
          </ul>
        </GuideRow>
        <GuideRow label="Try it">
          <pre className="overflow-x-auto rounded-lg border bg-muted/40 p-2.5 font-mono text-xs text-foreground">{curl}</pre>
        </GuideRow>
      </CardContent>
    </Card>
  )
}

function GuideRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="grid gap-1.5 sm:grid-cols-[7rem_minmax(0,1fr)] sm:gap-3">
      <p className="text-xs font-semibold tracking-wider text-muted-foreground uppercase">{label}</p>
      <div className="min-w-0">{children}</div>
    </div>
  )
}
