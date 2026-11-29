-- TEST1 ONLY: eeeusvsefoxbgshouqjb. Manual rollback of PC-MENDE-1989-20261129.
-- DO NOT run against production. Aborts if ANY imported row changed, was approved/published,
-- lost its source tag, or has acquired additional dependent records.
-- No learner data, original Mende revisions, or Krio drafts are deleted.
BEGIN;
SELECT pg_advisory_xact_lock(128526,2);
LOCK TABLE public.language_themes, public.lesson_vocabulary, public.lesson_vocabulary_revisions,
 public.language_questions, public.content_submissions, public.cultural_batches,
 public.cultural_content_links, public.cultural_relationships IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF (SELECT count(*) FROM public.lesson_vocabulary_revisions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%') <> 908
 OR (SELECT md5(string_agg(md5(to_jsonb(r)::text),',' ORDER BY id)) FROM public.lesson_vocabulary_revisions r WHERE review_note LIKE '[PC-MENDE-1989-20261129]%') IS DISTINCT FROM 'c3977da9aa6c6a23315296a68201ee0d'
 THEN RAISE EXCEPTION 'Vocabulary batch changed; abort rollback'; END IF;
 IF (SELECT count(*) FROM public.language_questions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%') <> 91
 OR (SELECT md5(string_agg(md5(to_jsonb(q)::text),',' ORDER BY id)) FROM public.language_questions q WHERE review_note LIKE '[PC-MENDE-1989-20261129]%') IS DISTINCT FROM '153eb0fe32f4b68956f86e4d2227fe7c'
 THEN RAISE EXCEPTION 'Question batch changed; abort rollback'; END IF;
 IF (SELECT count(*) FROM public.language_themes WHERE description LIKE '[PC-MENDE-1989-DRAFT]%') <> 12
 OR (SELECT md5(string_agg(md5(to_jsonb(t)::text),',' ORDER BY id)) FROM public.language_themes t WHERE description LIKE '[PC-MENDE-1989-DRAFT]%') IS DISTINCT FROM 'b2efce14b80bd7fe3cbf04bdfe38a40a'
 THEN RAISE EXCEPTION 'New theme metadata changed; abort rollback'; END IF;
 IF (SELECT count(*) FROM public.content_submissions WHERE source_reference LIKE '[PC-MENDE-1989-20261129]%') <> 269
 OR (SELECT md5(string_agg(md5(to_jsonb(c)::text),',' ORDER BY id)) FROM public.content_submissions c WHERE source_reference LIKE '[PC-MENDE-1989-20261129]%') IS DISTINCT FROM '46341fd932c5cfd3998f48a93cef2cf1'
 THEN RAISE EXCEPTION 'Review queue changed; abort rollback'; END IF;
 IF (SELECT count(*) FROM public.cultural_batches WHERE code='PC-MENDE-1989-20261129') <> 1
 OR (SELECT md5(string_agg(md5(to_jsonb(c)::text),',' ORDER BY id)) FROM public.cultural_batches c WHERE code='PC-MENDE-1989-20261129') IS DISTINCT FROM '09e1c42052b1918cbda45daf443aab46'
 THEN RAISE EXCEPTION 'Cultural batch changed; abort rollback'; END IF;
 IF EXISTS (SELECT 1 FROM public.lesson_vocabulary v JOIN public.lesson_vocabulary_revisions r ON r.id=v.id WHERE r.review_note LIKE '[PC-MENDE-1989-20261129]%')
 OR EXISTS (SELECT 1 FROM public.lesson_vocabulary v JOIN public.language_themes t ON t.id=v.theme_id WHERE t.description LIKE '[PC-MENDE-1989-DRAFT]%')
 OR EXISTS (SELECT 1 FROM public.lesson_vocabulary_revisions r JOIN public.language_themes t ON t.id=r.theme_id WHERE t.description LIKE '[PC-MENDE-1989-DRAFT]%' AND coalesce(r.review_note,'') NOT LIKE '[PC-MENDE-1989-20261129]%')
 OR EXISTS (SELECT 1 FROM public.language_questions q JOIN public.language_themes t ON t.id=q.theme_id WHERE t.description LIKE '[PC-MENDE-1989-DRAFT]%' AND coalesce(q.review_note,'') NOT LIKE '[PC-MENDE-1989-20261129]%')
 OR EXISTS (SELECT 1 FROM public.cultural_content_links l JOIN public.cultural_batches b ON b.id=l.batch_id WHERE b.code='PC-MENDE-1989-20261129')
 OR EXISTS (SELECT 1 FROM public.cultural_relationships l JOIN public.cultural_batches b ON b.id=l.batch_id WHERE b.code='PC-MENDE-1989-20261129')
 THEN RAISE EXCEPTION 'Published or additional dependent content exists; abort rollback'; END IF;
 IF EXISTS (SELECT 1 FROM public.lesson_vocabulary_revisions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%' AND status<>'draft')
 OR EXISTS (SELECT 1 FROM public.language_questions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%' AND status<>'draft')
 OR EXISTS (SELECT 1 FROM public.content_submissions WHERE source_reference LIKE '[PC-MENDE-1989-20261129]%' AND status<>'new')
 THEN RAISE EXCEPTION 'Batch no longer unreviewed; abort rollback'; END IF;
END $guard$;
DELETE FROM public.language_questions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%' AND status='draft';
DELETE FROM public.lesson_vocabulary_revisions WHERE review_note LIKE '[PC-MENDE-1989-20261129]%' AND status='draft';
DELETE FROM public.content_submissions WHERE source_reference LIKE '[PC-MENDE-1989-20261129]%' AND status='new';
DELETE FROM public.cultural_batches WHERE code='PC-MENDE-1989-20261129' AND status='draft';
DELETE FROM public.language_themes WHERE description LIKE '[PC-MENDE-1989-DRAFT]%' AND language_type_id='b20be96c-3091-440b-84b3-81419ada026f';
DROP POLICY IF EXISTS mende_manual_draft_themes_anon ON public.language_themes;
DROP POLICY IF EXISTS mende_manual_draft_themes_auth ON public.language_themes;
COMMIT;
-- The migration-history record remains intentionally; this is a compensating rollback, not deletion of migration history.
