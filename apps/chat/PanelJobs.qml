import QtQuick
import "kit/ui"
import "kit/views"

// PanelJobs is the JOBS tab: the project's jobs and their next fire, as a
// list; it reads them each time it opens.
JobsTable {
  jobs: Omunculus.talk.jobs.items
  active: true
  loading: !Omunculus.talk.jobs.loaded
  emptyText: Omunculus.talk.jobs.loaded ? "no job yet" : "reading the jobs"
  Component.onCompleted: Omunculus.talk.jobs.load()
}
