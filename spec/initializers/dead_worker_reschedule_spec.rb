#
# Copyright (C) 2026 - present Instructure, Inc.
#
# This file is part of Canvas.
#
# Canvas is free software: you can redistribute it and/or modify it under
# the terms of the GNU Affero General Public License as published by the Free
# Software Foundation, version 3 of the License.
#
# Canvas is distributed in the hope that it will be useful, but WITHOUT ANY
# WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
# A PARTICULAR PURPOSE. See the GNU Affero General Public License for more
# details.
#
# You should have received a copy of the GNU Affero General Public License along
# with this program. If not, see <http://www.gnu.org/licenses/>.

require File.expand_path('../spec_helper', File.dirname(__FILE__))

# MonitoringService lives in canvas_shim, whose test app runs delayed_job. This covers what
# happens to a dead worker's job under inst-jobs; canvas_shim covers which jobs get picked.
describe MonitoringService do
  class DeadWorkerHookedJob
    cattr_accessor :calls
    def perform; end
    def on_failure(error); (self.class.calls ||= []) << [:on_failure, error]; end
    def on_permanent_failure(error); (self.class.calls ||= []) << [:on_permanent_failure, error]; end
  end

  describe '.release_job_from_dead_worker' do
    let(:dead_lock) { 'ip-10-0-0-3.us-west-2.compute.internal:76' }

    before { DeadWorkerHookedJob.calls = [] }

    def dead_worker_job(attempts: 0, max_attempts: nil)
      job = Delayed::Job.create!(payload_object: DeadWorkerHookedJob.new, max_attempts: max_attempts)
      Delayed::Job.where(id: job.id).update_all(locked_by: dead_lock, locked_at: 10.minutes.ago, attempts: attempts)
      Delayed::Job.find(job.id)
    end

    it 'runs a one-attempt job again, later, without its failure hooks' do
      job = dead_worker_job(max_attempts: 1)
      expect(MonitoringService.release_job_from_dead_worker(job)).to eq :rerun

      job = Delayed::Job.find(job.id)
      expect(job).to have_attributes(locked_by: nil, locked_at: nil, attempts: 1, last_error: /went away/)
      expect(job.run_at).to be > Delayed::Job.db_time_now
      expect(DeadWorkerHookedJob.calls).to be_empty
    end

    it 'fails a one-attempt job on its third lost worker, through the failure hooks' do
      job = dead_worker_job(attempts: 2, max_attempts: 1)
      expect(MonitoringService.release_job_from_dead_worker(job)).to eq :failed

      expect(Delayed::Job.where(id: job.id)).to be_empty
      expect(Delayed::Job::Failed.find_by(original_job_id: job.id).last_error).to match(/10\.0\.0\.3 went away/)
      expect(DeadWorkerHookedJob.calls.map(&:first)).to eq [:on_failure, :on_permanent_failure]
    end

    it 'gives a job with the default max_attempts its normal attempts' do
      expect(MonitoringService.release_job_from_dead_worker(dead_worker_job(attempts: Delayed::Settings.max_attempts - 2))).to eq :rerun
      expect(MonitoringService.release_job_from_dead_worker(dead_worker_job(attempts: Delayed::Settings.max_attempts - 1))).to eq :failed
    end

    it "uses the job's own max_attempts when it allows more than three" do
      expect(MonitoringService.release_job_from_dead_worker(dead_worker_job(attempts: 3, max_attempts: 5))).to eq :rerun
      expect(MonitoringService.release_job_from_dead_worker(dead_worker_job(attempts: 4, max_attempts: 5))).to eq :failed
    end

    it 'leaves a job alone whose lock changed since it was loaded' do
      job = dead_worker_job
      Delayed::Job.where(id: job.id).update_all(locked_by: 'ip-10-0-0-4.us-west-2.compute.internal:80')

      expect(MonitoringService.release_job_from_dead_worker(job)).to be_nil
      expect(Delayed::Job.find(job.id)).to have_attributes(locked_by: 'ip-10-0-0-4.us-west-2.compute.internal:80', attempts: 0)
    end

    it 'hands the job back to the dead lock when releasing it fails, so the next run retries' do
      job = dead_worker_job
      allow(job).to receive(:save!).and_raise(ActiveRecord::StatementInvalid, 'canceling statement due to statement timeout')

      expect(MonitoringService.release_job_from_dead_worker(job)).to eq :error
      expect(Delayed::Job.find(job.id)).to have_attributes(locked_by: dead_lock, attempts: 0)
    end

    it 'lets the rerun job be picked up again once its run_at passes' do
      job = dead_worker_job
      MonitoringService.release_job_from_dead_worker(job)
      Timecop.travel(1.minute.from_now) do
        expect(Delayed::Job.get_and_lock_next_available('w2')).to eq job
      end
    end
  end

  describe 'the periodic job' do
    let(:periodic) { Delayed::Periodic.scheduled['Reschedule jobs from dead workers'] }

    it 'is enqueued at high priority, ahead of the backlog it clears' do
      Delayed::Job.where(strand: periodic.tag).delete_all

      expect(periodic.enqueue.priority).to eq Delayed::HIGH_PRIORITY
    end

    it 'runs the dead-worker check' do
      expect(MonitoringService).to receive(:reschedule_jobs_from_dead_workers)

      periodic.perform
    end
  end
end
