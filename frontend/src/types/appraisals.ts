import type { EmployeeSummary } from "@/types/employees"
import type { NarrativeKey } from "@/features/appraisals/constants"

/** The scope's workflow, in order. Mirrors the backend enum Appraisal#status. */
export type AppraisalStatus =
  | "draft"
  | "self_appraisal_open"
  | "employee_submitted"
  | "primary_review"
  | "secondary_review"
  | "final_review"
  | "appraisal_discussion"
  | "compensation_approval"
  | "released"
  | "employee_acknowledged"
  | "closed"
  /** One step per manager level — `reviewLevel` says which. */
  | "manager_review"

/**
 * Which party authored a revision: the employee, one manager level
 * (`reviewLevel`), or Admin/HR's Final review. primary/secondary_review are the
 * old fixed stages, still found on historical rows.
 */
export type AppraisalStage = "self_appraisal" | "manager_review" | "primary_review" | "secondary_review" | "final_review"

/** The three performance lenses (Past 60 / Current 25 / Future 15). */
export type AppraisalLens = "past" | "current_capability" | "future_readiness"

export type CommentVisibility = "employee_visible" | "management_only"

export type CycleStatus = "draft" | "active" | "closed" | "cancelled"

export type TemplateStatus = "draft" | "active" | "archived"

export interface AppraisalTemplateQuestion {
  id: string
  prompt: string
  description: string | null
  position: number
  selfRating: boolean
  managerRating: boolean
  requiresComment: boolean
  required: boolean
}

export interface AppraisalTemplateCategory {
  id: string
  name: string
  description: string | null
  lens: AppraisalLens
  weight: string | number
  position: number
  questions: AppraisalTemplateQuestion[]
}

export interface AppraisalTemplate {
  id: string
  name: string
  description: string | null
  status: TemplateStatus
  version: number
  lineageId: string | null
  /** True once a cycle has started against it — edit becomes "new version". */
  inUse: boolean
  totalWeight: number
  categories: AppraisalTemplateCategory[]
  /**
   * The configurable form the workbook defined, beyond the categories: the
   * perspectives, the development prompts, the final review and the rating
   * guide. Absent on a hand-built template, which is why every reader of it
   * falls back rather than assuming it is there.
   */
  structure?: TemplateStructure | null
  createdAt: string
}

export interface AppraisalCycle {
  id: string
  name: string
  description: string | null
  status: CycleStatus
  assessmentPeriodStart: string | null
  assessmentPeriodEnd: string | null
  startsOn: string | null
  employeeSubmissionDeadline: string | null
  primaryReviewDeadline: string | null
  secondaryReviewDeadline: string | null
  finalizationDeadline: string | null
  compensationEffectiveDate: string | null
  secondaryReviewEnabled: boolean
  reviewType: string
  appraisalTemplateId: string
  templateName: string | null
  templateVersion: number | null
  started: boolean
  startedAt: string | null
  closedAt: string | null
  eligibleCount: number
  appraisalCount: number
  statusCounts: Partial<Record<AppraisalStatus, number>>
  createdAt: string
}

export interface AppraisalCycleDetail extends AppraisalCycle {
  eligibleEmployees: EmployeeSummary[]
  /** Only present on the response to starting a cycle. */
  createdCount?: number
  skipped?: { employeeId: string; name: string; reason: string }[]
}

export interface AppraisalSummary {
  id: string
  status: AppraisalStatus
  appraisalCycleId: string
  employeeId: string
  cycleName: string | null
  employeeName: string | null
  employeeCode: string | null
  calculatedScore: string | null
  finalScore: string | null
  effectiveScore: string | null
  releasedAt: string | null
  acknowledgedAt: string | null
  /** The manager level whose turn it is, while `status` is manager_review. */
  reviewLevel: number | null
  /** The reviewer chain, level 1 first. */
  reviewerNames: string[]
  primaryManagerName: string | null
  currentVersion: number | null
}

export interface AppraisalAnswer {
  id: string
  appraisalTemplateQuestionId: string
  rating: number | null
  comment: string | null
}

/** One immutable version. Which ones arrive is decided server-side. */
export interface AppraisalRevision {
  /** Answers to the template's own fields, keyed by the workbook's field key. */
  responses?: Record<string, string> | null
  id: string
  versionNumber: number
  label: string
  stage: AppraisalStage
  /** The manager level that wrote it, for a manager_review revision. */
  reviewLevel?: number | null
  submittedAt: string
  calculatedScore: string | null
  authorName: string | null
  summary: string | null
  achievements: string | null
  strengths: string | null
  improvementAreas: string | null
  trainingNeeds: string | null
  nextPeriodGoals: string | null
  answers: AppraisalAnswer[]
}

export interface AppraisalComment {
  id: string
  body: string
  visibility: CommentVisibility
  appraisalRevisionId: string | null
  authorName: string | null
  createdAt: string
}

export interface AppraisalTransition {
  id: string
  fromStatus: AppraisalStatus | null
  toStatus: AppraisalStatus
  actorName: string | null
  notes: string | null
  createdAt: string
}

export interface AppraisalScoreOverride {
  id: string
  previousScore: string | null
  newScore: string
  reason: string
  actorName: string | null
  createdAt: string
}

/**
 * §17 + §18. Increment and promotion are independent — there is deliberately
 * no single "decision" field forcing them to move together — and what was
 * RECOMMENDED is kept apart from what was APPROVED.
 */
export interface AppraisalCompensationDecision {
  id: string
  currentCompensation: string | null
  lastIncrementPercentage: string | null
  lastIncrementOn: string | null
  recommendedIncrementPercentage: string | null
  recommendedCompensation: string | null
  approvedIncrementPercentage: string | null
  approvedCompensation: string | null
  effectiveDate: string | null
  managementComments: string | null
  promotionRecommendation: "none" | "recommended" | "not_recommended" | "deferred"
  currentDesignationId: string | null
  currentDesignationTitle: string | null
  proposedDesignationId: string | null
  proposedDesignationTitle: string | null
  promotionReason: string | null
  promotionEffectiveDate: string | null
  newResponsibilities: string | null
  anyDecision: boolean
  updatedBy: string | null
  updatedAt: string
}

/**
 * What THIS viewer is to this appraisal and what they may do right now.
 * Computed server-side by Appraisals::DetailPresenter so the UI never
 * re-derives an authorization rule the backend already decided.
 */
export interface AppraisalViewer {
  level: "primary" | "secondary" | "final" | null
  isSubject: boolean
  isAdministrator: boolean
  canSaveSelfDraft: boolean
  /** A reviewer at their own stage — may save their review in progress. */
  canSaveReviewDraft: boolean
  canSubmitSelf: boolean
  /** Identity documents ("Aadhaar", "PAN") the employee must upload before submitting their self-appraisal. */
  missingIdentityDocuments: string[]
  canSubmitReview: boolean
  /** The Final review after the manager levels: rates without evidence boxes. */
  evidenceHidden: boolean
  /** Admin/HR at the Final review, which is optional — they may skip it. */
  canSkipFinalReview: boolean
  canReturnForCorrection: boolean
  canAdvance: boolean
  canOverrideScore: boolean
  canRelease: boolean
  /** Same value as canSign — kept for older callers. */
  canAcknowledge: boolean
  /** The subject, after release, before they have signed the letter. */
  canSign: boolean
  canManageCompensation: boolean
  canSetManagementOnlyComment: boolean
  visibleRevisionStages: AppraisalStage[]
}

/**
 * The employee's work in progress. Deliberately NOT an AppraisalRevision: a
 * revision is immutable and numbered, and a step-by-step form saving as it goes
 * would otherwise mint a new V-number every few seconds. Sent to the subject
 * alone — nobody reviews a draft.
 */
export interface SelfAppraisalDraft {
  answers: { questionId: string; rating: number | null; comment: string | null }[]
  narrative: Partial<Record<NarrativeKey, string>>
  /** In-progress answers to the template's own fields, keyed by workbook key. */
  responses?: Record<string, string> | null
  /** Which wizard step they had reached, so they resume where they stopped. */
  step: number | null
  savedAt: string | null
}

export interface AppraisalDetail extends AppraisalSummary {
  /** The subject's own compact record, for the page header. */
  employee: EmployeeSummary | null
  cycle: AppraisalCycle
  /** The cycle's FROZEN template — never the newest version. */
  template: AppraisalTemplate
  revisions: AppraisalRevision[]
  comments: AppraisalComment[]
  transitions: AppraisalTransition[]
  scoreOverrides: AppraisalScoreOverride[]
  compensation: AppraisalCompensationDecision | null
  /** Empty unless the viewer may record a promotion. */
  designationOptions: { id: string; title: string }[]
  /** The reviewer chain, level 1 first. */
  managers: {
    level: number
    employee: EmployeeSummary | null
    /** The last manager, when Admin/HR: their review is the Final review too. */
    alsoFinalReviewer?: boolean
  }[]
  viewer: AppraisalViewer
  /** Null for everyone but the employee, and once they have submitted. */
  selfAppraisalDraft: SelfAppraisalDraft | null
  /** The viewer's own unsubmitted review at the current stage. Same shape. */
  reviewDraft: SelfAppraisalDraft | null
  /** Admin/HR's Discussion decision; null for everyone else. */
  discussion: AppraisalDiscussion | null
  /**
   * The appraisal letter. Null until there is one this viewer may read: the
   * subject after release, Admin/HR, and reviewers once it has been signed.
   */
  letter?: AppraisalLetter | null
}

export interface AppraisalLetter {
  available: boolean
  signed: boolean
  signedAt: string | null
  signedName: string | null
  signatureMethod: "drawn" | "uploaded" | null
  /** SHA-256 of the unsigned letter the signature was given against. */
  sha256: string | null
}

export interface AppraisalListParams {
  cycleId?: string
  status?: AppraisalStatus
  employeeId?: string
  scope?: "mine" | "pending"
  /** 1-based. */
  page?: number
  /** Defaults to 10 on the server, capped at 100. */
  perPage?: number
  /** Searches employee name, code and email — in SQL, not in the browser. */
  q?: string
}

export interface PageMeta {
  page: number
  perPage: number
  totalPages: number
  totalCount: number
}

export interface AppNotification {
  id: string
  category: string
  title: string
  body: string | null
  actionUrl: string | null
  readAt: string | null
  createdAt: string
}

/** One parsed spreadsheet row, as returned by the preview step. Never saved. */
export interface ImportPreviewRow {
  questionId: string
  prompt: string
  /** The value that will be filled in: the employee's own column. */
  rating: number | null
  comment: string
  /** Both columns of the workbook, carried so the preview can show the whole
   *  document. Only the self pair is ever adopted as the employee's answer. */
  selfRating?: number | null
  selfComment?: string | null
  managerRating?: number | null
  managerComment?: string | null
  errors: string[]
}

/** One of the template's own free-text or perspective fields, filled in. */
export interface ImportPreviewResponse {
  /** The template's field key. In value position because the API camelises
   *  property names, which would otherwise rewrite it into something the form
   *  doesn't recognise. */
  key: string
  value: string
}

/** A label in the workbook that this appraisal's template has no home for. */
export interface ImportPreviewUnmatched {
  label: string
  section: string
  reason: string
}

/** A field the form asks for that the uploaded workbook didn't carry. */
export interface ImportPreviewMissingField {
  key: string
  label: string
  section: string
}

export interface ImportPreview {
  /**
   * "answer_sheet" for the Question ID sheet the Export button produces;
   * "full_form" for a filled-in copy of the company appraisal workbook.
   */
  layout: "answer_sheet" | "full_form"
  rows: ImportPreviewRow[]
  validCount: number
  invalidCount: number
  /** How many questions the file actually answered. */
  answeredCount: number
  totalQuestions: number
  responses: ImportPreviewResponse[]
  employeeFields: { key: string; label: string; value: string | null }[]
  unmatched: ImportPreviewUnmatched[]
  missingFields: ImportPreviewMissingField[]
}

/**
 * A template parsed out of a spreadsheet. Nothing is saved by the upload — this
 * is what the admin reviews, edits in the builder and then creates normally, so
 * an imported template goes through exactly the same rules as a typed one.
 */
export interface TemplateImportQuestion {
  prompt: string
  description: string | null
  selfRating: boolean
  managerRating: boolean
  requiresComment: boolean
  required: boolean
}

export interface TemplateImportCategory {
  name: string
  /**
   * Null when the workbook never said. A sectioned company workbook lists its
   * perspectives in their own block and does not map each area to one, so the
   * importer reports the gap instead of inventing a mapping — the admin picks.
   */
  lens: AppraisalLens | null
  weight: number
  position: number
  description?: string | null
  /** The workbook's own answer columns, carried through so a filled-in file isn't read as empty. */
  captures?: {
    selfComments: string | null
    selfRating: string | null
    managerComments: string | null
    managerRating: string | null
  }
  questions: TemplateImportQuestion[]
  errors: string[]
}

export interface TemplateImportLabelledField {
  label: string
  value: string | null
}

export interface TemplateImportPerspective {
  name: string
  lens: AppraisalLens | null
  weight: number | null
  assessmentFocus: string | null
  managerRating: string | null
  managerSummary: string | null
}

export interface TemplateImportRatingGuideRow {
  rating: number | null
  level: string | null
  definition: string | null
}

/** A field the TEMPLATE defines, rendered by the wizard rather than hardcoded. */
export interface TemplateField {
  key: string
  label: string
  description?: string | null
  weight?: number | null
  input?: string
  /** Who answers it, when a section mixes both (the Final Review block). */
  audience?: "reviewer" | "employee" | null
}

/**
 * One wizard step, as the imported workbook defines it. The appraisal form
 * renders these in order — nothing about "Your year in your words" or
 * "Looking ahead" is compiled into the frontend any more.
 */
export interface TemplateWizardSection {
  key: string
  kind: "perspectives" | "long_text"
  title: string
  caption?: string | null
  /** "reviewer" marks a section the employee never fills in (e.g. Final Review). */
  audience?: "reviewer" | "employee" | null
  fields: TemplateField[]
}

export interface TemplateStructure {
  title?: string | null
  assessmentPeriod?: string | null
  employeeFields?: { fields: TemplateImportLabelledField[]; missing: string[] }
  perspectives?: TemplateImportPerspective[]
  developmentFields?: TemplateImportLabelledField[]
  finalReviewFields?: TemplateImportLabelledField[]
  ratingGuide?: TemplateImportRatingGuideRow[]
  notes?: string[]
  wizardSections?: TemplateWizardSection[]
}

export interface TemplateImportPreview {
  /** "sectioned" for a full company workbook, "flat" for one row per question. */
  layout?: "sectioned" | "flat"
  title?: string | null
  subtitle?: string | null
  assessmentPeriod?: string | null
  employeeFields?: { fields: TemplateImportLabelledField[]; missing: string[] }
  categories: TemplateImportCategory[]
  totalWeight: number
  /** Whether the weights total exactly 100 — the same rule activation enforces. */
  weightsValid: boolean
  questionCount: number
  totals?: { totalWeight: number | null; label: string | null; overallScoreLabel: string | null } | null
  perspectives?: TemplateImportPerspective[]
  developmentFields?: TemplateImportLabelledField[]
  finalReviewFields?: TemplateImportLabelledField[]
  ratingGuide?: TemplateImportRatingGuideRow[]
  notes?: string[]
  warnings?: string[]
  errors: string[]
  /**
   * Rows carrying content that no section understood. Empty is the contract:
   * anything the parser can't place is reported here rather than dropped.
   */
  unmappedRows?: { row: number; content: string }[]
  wizardSections?: TemplateWizardSection[]
}

/** One row of the §16 calibration dashboard. */
export interface CalibrationRow {
  appraisalId: string
  employeeId: string
  employeeName: string
  employeeCode: string
  designation: string | null
  currentLevel: string | null
  status: AppraisalStatus
  selfRating: number | null
  managerRating: number | null
  weightedScore: number | null
  finalRating: number | null
  overridden: boolean
  gap: number | null
  /** Self and manager disagree by 2+ points — worth a human look, not a rule. */
  flagged: boolean
  primaryManager: string | null
  finalManager: string | null
  released: boolean
}

export interface Calibration {
  rows: CalibrationRow[]
  summary: {
    total: number
    flagged: number
    awaitingReview: number
    released: number
    distribution: Record<string, number>
  }
}

/**
 * The letter's compensation table, one MONTHLY rupee amount per row. The
 * monthly gross is the earnings rows only — the two E.P.F. rows sit outside it.
 */
export interface CompensationBreakdown {
  basic: string | number | null
  hra: string | number | null
  epfEmployee: string | number | null
  conveyance: string | number | null
  specialAllowance: string | number | null
  incentive: string | number | null
  others: string | number | null
  epfEmployer: string | number | null
}

export type BreakdownKey = keyof CompensationBreakdown

/**
 * The company's rules for splitting a monthly gross into the table, set in
 * All Settings → Salary structure & letter. Special allowance has no rule: it
 * is whatever the gross has left over.
 */
export interface SalaryStructureRules {
  basicPercentOfGross: string | number
  hraPercentOfBasic: string | number
  conveyanceAmount: string | number
  epfEmployeePercentOfBasic: string | number
  epfEmployerPercentOfBasic: string | number
  incentiveAmount: string | number
  othersAmount: string | number
}

/** The Discussion step's choice, made by Admin/HR before release. */
export interface AppraisalDiscussion {
  /**
   * Current MONTHLY gross — as saved, or, until it is, the employee's latest
   * pay record ÷ 12 (only for a viewer who may read pay records).
   */
  currentCompensation: string | null
  /** True when `currentCompensation` came from the pay record, not a save. */
  currentCompensationPrefilled: boolean
  incrementPercentage: string | null
  /** New MONTHLY gross. */
  approvedCompensation: string | null
  /** As saved; null until a decision has been saved. */
  breakdown: CompensationBreakdown | null
  effectiveDate: string | null
  nextAppraisalOn: string | null
  /** true = promote, false = not promoting, null = not decided yet. */
  promote: boolean | null
  proposedDesignationId: string | null
  proposedDesignationTitle: string | null
  promotionReason: string | null
  canEdit: boolean
  /** The company's rules, so the table can be re-filled as the gross changes. */
  salaryRules: SalaryStructureRules
}
