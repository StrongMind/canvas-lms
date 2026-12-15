# Copyright (C) 2017 - present Instructure, Inc.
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
#

require File.expand_path(File.dirname(__FILE__) + '/../../spec_helper.rb')

describe Attachments::S3Storage do
  describe "#sign_policy" do
    # example values from http://docs.aws.amazon.com/AmazonS3/latest/API/sigv4-post-example.html
    let(:attachment) { attachment_model }
    let(:access_key_id) { "AKIAIOSFODNN7EXAMPLE" }
    let(:secret_access_key) { "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY" }
    let(:datetime) { "20151229T000000Z" }
    let(:string_to_sign) { <<-STS.gsub("\n", "") }
eyAiZXhwaXJhdGlvbiI6ICIyMDE1LTEyLTMwVDEyOjAwOjAwLjAwMFoiLA0KICAiY29uZ
Gl0aW9ucyI6IFsNCiAgICB7ImJ1Y2tldCI6ICJzaWd2NGV4YW1wbGVidWNrZXQifSwNCi
AgICBbInN0YXJ0cy13aXRoIiwgIiRrZXkiLCAidXNlci91c2VyMS8iXSwNCiAgICB7ImF
jbCI6ICJwdWJsaWMtcmVhZCJ9LA0KICAgIHsic3VjY2Vzc19hY3Rpb25fcmVkaXJlY3Qi
OiAiaHR0cDovL3NpZ3Y0ZXhhbXBsZWJ1Y2tldC5zMy5hbWF6b25hd3MuY29tL3N1Y2Nlc
3NmdWxfdXBsb2FkLmh0bWwifSwNCiAgICBbInN0YXJ0cy13aXRoIiwgIiRDb250ZW50LV
R5cGUiLCAiaW1hZ2UvIl0sDQogICAgeyJ4LWFtei1tZXRhLXV1aWQiOiAiMTQzNjUxMjM
2NTEyNzQifSwNCiAgICB7IngtYW16LXNlcnZlci1zaWRlLWVuY3J5cHRpb24iOiAiQUVT
MjU2In0sDQogICAgWyJzdGFydHMtd2l0aCIsICIkeC1hbXotbWV0YS10YWciLCAiIl0sD
QoNCiAgICB7IngtYW16LWNyZWRlbnRpYWwiOiAiQUtJQUlPU0ZPRE5ON0VYQU1QTEUvMj
AxNTEyMjkvdXMtZWFzdC0xL3MzL2F3czRfcmVxdWVzdCJ9LA0KICAgIHsieC1hbXotYWx
nb3JpdGhtIjogIkFXUzQtSE1BQy1TSEEyNTYifSwNCiAgICB7IngtYW16LWRhdGUiOiAi
MjAxNTEyMjlUMDAwMDAwWiIgfQ0KICBdDQp9
STS
    let(:signature) { "8afdbf4008c03f22c2cd3cdb72e4afbb1f6a588f3255ac628749a66d7f09699e" }
    let(:credentials) { Aws::Credentials.new(access_key_id, secret_access_key) }
    let(:bucket) do
      config = double("config", {
        credentials: credentials,
        region: "us-east-1"
      })
      client = double("client", config: config)
      double("bucket", client: client, name: "sigv4examplebucket")
    end

    it "follows the v4 signing example from AWS" do
      client = double("client", client: config)
      allow(attachment).to receive(:bucket).and_return(bucket)
      store = Attachments::S3Storage.new(attachment)
      sig_key, sig_val = store.sign_policy(string_to_sign, datetime)
      expect(sig_val).to eq signature
    end

    context "with static keys" do
      before { allow(attachment).to receive(:bucket).and_return(bucket) }

      it "does not add a security token" do
        store = Attachments::S3Storage.new(attachment)
        expect(store.cred_params(datetime)).to eq({
          'x-amz-credential' => "#{access_key_id}/20151229/us-east-1/s3/aws4_request",
          'x-amz-algorithm' => "AWS4-HMAC-SHA256",
          'x-amz-date' => datetime
        })
      end
    end

    context "with role credentials" do
      let(:role_credentials) { Aws::Credentials.new("ASIAROLEEXAMPLE", secret_access_key, "role-session-token") }
      let(:credentials) { double("provider", credentials: role_credentials) }
      let(:store) { Attachments::S3Storage.new(attachment) }

      before { allow(attachment).to receive(:bucket).and_return(bucket) }

      it "uses the resolved access key and adds the session token" do
        params = store.cred_params(datetime)
        expect(params['x-amz-credential']).to eq "ASIAROLEEXAMPLE/20151229/us-east-1/s3/aws4_request"
        expect(params['x-amz-security-token']).to eq "role-session-token"
      end

      it "adds the session token to the policy conditions" do
        policy = store.amend_policy_conditions({ 'conditions' => [] }, datetime: datetime)
        expect(policy['conditions']).to include({ 'x-amz-security-token' => "role-session-token" })
      end

      it "signs with the resolved secret" do
        _sig_key, sig_val = store.sign_policy(string_to_sign, datetime)
        expect(sig_val).to eq signature
      end

      it "uses one credential snapshot for the credential and the signature" do
        rotated = Aws::Credentials.new("ASIAROTATED", "rotated-secret", "rotated-token")
        allow(credentials).to receive(:credentials).and_return(role_credentials, rotated)

        expect(store.cred_params(datetime)['x-amz-credential']).to start_with "ASIAROLEEXAMPLE/"
        _sig_key, sig_val = store.sign_policy(string_to_sign, datetime)
        expect(sig_val).to eq signature

        expect(store.cred_params("20151230T000000Z")['x-amz-credential']).to start_with "ASIAROTATED/"
      end
    end
  end
end
