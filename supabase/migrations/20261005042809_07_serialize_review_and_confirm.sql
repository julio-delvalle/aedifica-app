-- M2.5: serialize detection reviews with scan confirmation.
--
-- Defect fixed: confirm_scan locks only the scan row (SELECT ... FOR UPDATE)
-- and reads detections without locking them, while a review PATCH checks
-- "scan is pending_review" through its RLS policy with a plain, non-locking
-- read. Neither waits for the other, so a review could change a detection
-- while the scan was being confirmed (in either order) and the confirmed
-- inventory would no longer match the final reviewed detections.
--
-- Fix: before any UPDATE of a detection, take FOR SHARE on its parent scan
-- row and require it to still be pending_review.
--   * FOR SHARE conflicts with confirm_scan's FOR UPDATE (and with the
--     UPDATE that cancels a scan), so the two serialize on the scan row.
--   * Confirmation first: the review waits; once confirm_scan commits, the
--     lock re-reads the latest scan row, sees 'confirmed', and the review
--     fails. Review first: confirm_scan waits for the review to commit, and
--     its later statements see the reviewed values.
--   * FOR SHARE locks on the scan row are compatible with each other, so
--     reviews of different detections of the same scan do not block one
--     another through the scan. Two updates of the same detection can
--     still wait for each other on that detection's own row lock.
-- confirm_scan, create_scan, grants and policies are unchanged.

create function public.detections_require_pending_scan()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_status text;
begin
    select s.status into v_status
    from public.scans as s
    where s.id = new.scan_id
    for share;

    if v_status is distinct from 'pending_review' then
        raise exception 'scan is not pending review';
    end if;

    return new;
end;
$$;

revoke execute on function public.detections_require_pending_scan() from public;
revoke execute on function public.detections_require_pending_scan() from anon;
revoke execute on function public.detections_require_pending_scan() from authenticated;

create trigger detections_require_pending_scan
    before update on public.detections
    for each row
    execute function public.detections_require_pending_scan();
