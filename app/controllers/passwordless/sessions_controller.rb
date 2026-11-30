# frozen_string_literal: true

module Passwordless
  # Controller for managing Passwordless sessions
  class SessionsController < Passwordless.config.parent_controller.constantize
    include ControllerHelpers

    helper_method :email_field

    # get '/:resource/sign_in'
    #   Assigns an email_field and new Session to be used by new view.
    #   renders sessions/new.html.erb.
    def new
      @session = Session.new
    end

    # post '/:resource/sign_in'
    #   Creates a new Session record then sends the magic link
    #   redirects to sign in page with generic flash message.
    def create
      @resource = find_authenticatable
      return handle_resource_not_found unless @resource

      @session = build_passwordless_session(@resource)

      if @session.save
        call_after_session_save
        redirect_to_verify(@session)
      else
        flash.now.alert = I18n.t("passwordless.sessions.create.error")
        render(:new, status: :unprocessable_entity)
      end
    end

    # get "/:resource/sign_in/:id"
    #   Shows the form for confirming a Session record.
    #   renders sessions/show.html.erb.
    def show
      @session = find_passwordless_session_or_paranoid
    end

    # patch "/:resource/sign_in/:id"
    #   User submits the form for confirming a Session record.
    #   Looks up session record by provided token. Signs in user if a match
    #   is found. Redirects to either the user's original destination
    #   or _Passwordless.config.success_redirect_path_.
    #
    # @see ControllerHelpers#sign_in
    # @see ControllerHelpers#save_passwordless_redirect_location!
    def update
      @session = find_passwordless_session_or_paranoid

      authenticate_and_sign_in(@session, passwordless_session_params[:token])
    end

    # get "/:resource/sign_in/:id/:token"
    #   User visits the link sent to them via email.
    #   By default, renders a confirmation form so email link scanners and
    #   prefetchers cannot consume single-use tokens via GET.
    #   When `Passwordless.config.confirm_on_get` is true, signs in immediately.
    #
    # @see ControllerHelpers#sign_in
    # @see ControllerHelpers#save_passwordless_redirect_location!
    def confirm
      # Some email clients will visit links in emails to check if they are
      # safe. We don't want to sign in the user in that case.
      return head(:ok) if request.head?

      @session = find_passwordless_session_or_paranoid

      if Passwordless.config.confirm_on_get
        authenticate_and_sign_in(@session, params[:token])
      else
        @token = params[:token]
        @destination_path = params[:destination_path]
        render(:confirm)
      end
    end

    # delete '/:resource/sign_out'
    #   Signs user out. Redirects to root_path
    # @see ControllerHelpers#sign_out
    def destroy
      sign_out(authenticatable_class)

      redirect_to(
        passwordless_sign_out_redirect_path,
        notice: I18n.t("passwordless.sessions.destroy.signed_out"),
        **redirect_to_options
      )
    end

    protected

    def passwordless_sign_out_redirect_path
      call_or_return(Passwordless.config.sign_out_redirect_path)
    end

    def passwordless_failure_redirect_path
      call_or_return(Passwordless.config.failure_redirect_path)
    end

    def passwordless_query_redirect_path
      destination = params[:destination_path]
      return if destination.blank?

      query_redirect_uri = URI.parse(destination)
      request_uri = URI.parse(request.url)

      if query_redirect_uri.scheme.nil? && query_redirect_uri.host.nil?
        return unless destination.start_with?("/") && !destination.start_with?("//")

        query_redirect_uri.to_s
      elsif %w[http https].include?(query_redirect_uri.scheme) &&
          query_redirect_uri.host == request_uri.host &&
          query_redirect_uri.port == request_uri.port
        query_redirect_uri.to_s
      end
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    def passwordless_success_redirect_path(authenticatable)
      if Passwordless.config.redirect_back_after_sign_in
        session_redirect_url = reset_passwordless_redirect_location!(authenticatable_class)
        redirect_back_path = passwordless_query_redirect_path || session_redirect_url
        return redirect_back_path if redirect_back_path
      end

      success_redirect_path = Passwordless.config.success_redirect_path
      return success_redirect_path unless success_redirect_path.respond_to?(:call)

      if success_redirect_path.arity.zero?
        instance_exec(&success_redirect_path)
      else
        instance_exec(authenticatable, &success_redirect_path)
      end
    end

    private

    def authenticate_and_sign_in(session, token)
      unless session.persisted?
        return redirect_to_failure(:too_many_attempts) if record_paranoid_attempt_exceeded?(session)

        flash.now.alert = I18n.t("passwordless.sessions.errors.invalid_token")
        return render(:show, status: :forbidden)
      end

      unless session.authenticate(token)
        return redirect_to_failure(:too_many_attempts) if session.max_attempts_exceeded?

        flash.now.alert = I18n.t("passwordless.sessions.errors.invalid_token")
        return render(:show, status: :forbidden)
      end

      sign_in(session)
      call_after_session_confirm(session, request)
      redirect_to(
        passwordless_success_redirect_path(session.authenticatable),
        status: :see_other,
        **redirect_to_options
      )
    rescue Errors::TooManyAttemptsError
      redirect_to_failure(:too_many_attempts)
    rescue Errors::TokenAlreadyClaimedError
      redirect_to_failure(:token_claimed)
    rescue Errors::SessionTimedOutError
      redirect_to_failure(:session_expired)
    end

    def record_paranoid_attempt_exceeded?(session)
      max = Passwordless.config.max_token_attempts
      return false unless max

      key = "passwordless_paranoid_attempts--#{session.identifier}"
      attempts = (self.session[key] || 0) + 1
      self.session[key] = attempts
      attempts >= max
    end

    def redirect_to_failure(error)
      flash.alert = I18n.t("passwordless.sessions.errors.#{error}")
      redirect_to(passwordless_failure_redirect_path, status: :see_other, **redirect_to_options)
    end

    def redirect_to_verify(session_or_resource, id: nil)
      id ||= session_or_resource.to_param
      redirect_to(
        Passwordless.context.path_for(
          session_or_resource,
          id: id,
          action: "show",
          **default_url_options
        ),
        flash: {notice: I18n.t("passwordless.sessions.create.email_sent")}
      )
    end

    def authenticatable
      params.fetch(:authenticatable)
    end

    def authenticatable_type
      authenticatable.to_s.camelize
    end

    def authenticatable_class
      authenticatable_type.constantize
    end

    def call_or_return(value)
      value.respond_to?(:call) ? instance_exec(&value) : value
    end

    def call_after_session_confirm(session, request)
      return unless Passwordless.config.after_session_confirm.respond_to?(:call)

      Passwordless.config.after_session_confirm.call(session, request)
    end

    def find_authenticatable
      if authenticatable_class.respond_to?(:fetch_resource_for_passwordless)
        authenticatable_class.fetch_resource_for_passwordless(normalized_email_param)
      else
        column = authenticatable_class.connection.quote_column_name(email_field)
        authenticatable_class.where("lower(#{column}) = ?", normalized_email_param).first
      end
    rescue ActiveRecord::RecordNotFound
      nil
    end

    def normalized_email_param
      passwordless_session_params[email_field].to_s.downcase.strip
    end

    def handle_resource_not_found
      if Passwordless.config.paranoid
        redirect_to_verify(authenticatable_class.model_name.to_s.tableize, id: SecureRandom.uuid)
      else
        @session = Session.new
        flash.now.alert = I18n.t("passwordless.sessions.create.not_found")
        render(:new, status: :not_found)
      end
    end

    def call_after_session_save
      if Passwordless.config.after_session_save.arity == 2
        Passwordless.config.after_session_save.call(@session, request)
      else
        Passwordless.config.after_session_save.call(@session)
      end
    end

    def email_field
      authenticatable_class.passwordless_email_field
    rescue NoMethodError
      raise(
        Errors::MissingEmailFieldError,
        <<~MSG,
          undefined method `passwordless_email_field' for #{authenticatable_type}

          Remember to add something like `passwordless_with :email` to your model
        MSG
        caller[1..]
      )
    end

    def redirect_to_options
      Passwordless.config.redirect_to_response_options || {}
    end

    def passwordless_session
      @passwordless_session ||= Session.find_by!(
        identifier: params[:id],
        authenticatable_type: authenticatable_type
      )
    end

    def find_passwordless_session_or_paranoid
      return passwordless_session unless Passwordless.config.paranoid

      Session.find_by(identifier: params[:id], authenticatable_type: authenticatable_type) ||
        Session.new(identifier: params[:id])
    end

    def passwordless_session_params
      params.require(:passwordless).permit(:token, email_field)
    end
  end
end
