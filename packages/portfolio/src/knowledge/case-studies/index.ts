import { GAMEZILLA_CASE_STUDY } from './gamezilla';
import { EMULATES_CASE_STUDY } from './emulates';
import type { CaseStudy } from './types';
import { WORKSPACE_CASE_STUDY } from './workspace-platform';

export type { CaseStudy } from './types';
export { CASE_STUDY_SECTIONS } from './types';

/**
 * Long-form write-ups of flagship projects. Triangulator's
 * is waiting on facts only Chris has (CONTENT_QUESTIONS.md); writing it from
 * screenshots would be guessing.
 */
export const CASE_STUDIES: readonly CaseStudy[] = [
  EMULATES_CASE_STUDY,
  GAMEZILLA_CASE_STUDY,
  WORKSPACE_CASE_STUDY,
];

export const caseStudyFor = (projectId: string): CaseStudy | undefined =>
  CASE_STUDIES.find((study) => study.projectId === projectId);
