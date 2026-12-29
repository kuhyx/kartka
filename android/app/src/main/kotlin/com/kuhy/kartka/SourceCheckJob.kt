package com.kuhy.kartka

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context

/** One stretch of time Android gave; [finish] hands it back early. */
class JobRun(private val service: JobService, private val params: JobParameters) {
    fun finish() = service.jobFinished(params, false)
}

/**
 * The check of all sources without the app on the screen (docs/DOCS-source-
 * check.md): once a day on the charger with a network. Dart decides whether
 * one is due. Android ends a job after 10 minutes or more; the check then
 * goes on in the next one, which Android starts by itself.
 */
class SourceCheckJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        AppEngine.start(application, JobRun(this, params))
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        AppEngine.stop()
        return true
    }

    companion object {
        private const val ID = 1
        private const val DAY_MS = 24 * 60 * 60 * 1000L

        /** Keeps the job scheduled, in the real app only (not in a test slot). */
        fun schedule(context: Context) {
            if (context.packageName != "com.kuhy.kartka") return
            val jobs = context.getSystemService(JobScheduler::class.java)
            // Scheduling it again would stop one that runs.
            if (jobs.getPendingJob(ID) != null) return
            jobs.schedule(
                JobInfo.Builder(ID, ComponentName(context, SourceCheckJob::class.java))
                    .setPeriodic(DAY_MS)
                    .setRequiresCharging(true)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setBackoffCriteria(JobInfo.DEFAULT_INITIAL_BACKOFF_MILLIS, JobInfo.BACKOFF_POLICY_LINEAR)
                    .setPersisted(true)
                    .build())
        }
    }
}
