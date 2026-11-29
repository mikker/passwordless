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

      if @resource.nil?
        return handle_resource_not_found
      end

      @session = build_passwordless_session(@resource)

      if @session.save
        call_after_session_save

        redirect_to(
          Passwordless.context.path_for(
            @session,
            id: @session.to_param,
            action: "show",
            **default_url_options
          ),
          flash: {notice: I18n.t("passwordless.sessions.create.email_sent")}
        )
      else
        flash.now.alert = I18n.t("passwordless.sessions.create.error")
        render(:new, status: :unprocessable_entity)
      end

    rescue ActiveRecord::RecordNotFound
      @session = Session.new

      flash.now.alert = I18n.t("passwordless.sessions.create.not_found")
      render(:new, status: :not_found)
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

      @session = passwordless_session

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
      success_redirect_path = Passwordless.config.success_redirect_path

      if success_redirect_path.respond_to?(:call)
        success_redirect_path = call_or_return(
          success_redirect_path,
          *[authenticatable].first(success_redirect_path.arity)
        )
      end

      if Passwordless.config.redirect_back_after_sign_in
        session_redirect_url = reset_passwordless_redirect_location!(authenticatable_class)
        return passwordless_query_redirect_path || session_redirect_url || success_redirect_path
      end

      success_redirect_path
    end

    private

    def authenticate_and_sign_in(session, token)
      if session.persisted? && session.authenticate(token)
        sign_in(session)
        call_after_session_confirm(session, request)
        redirect_to(
          passwordless_success_redirect_path(session.authenticatable),
          status: :see_other,
          **redirect_to_options
        )
      elsif session.persisted? && session.max_attempts_exceeded?
        flash.alert = I18n.t("passwordless.sessions.errors.too_many_attempts")
        redirect_to(passwordless_failure_redirect_path, status: :see_other, **redirect_to_options)
      else
        flash.now.alert = I18n.t("passwordless.sessions.errors.invalid_token")
        render(status: :forbidden, action: "show")
      end

    rescue Errors::TooManyAttemptsError
      flash.alert = I18n.t("passwordless.sessions.errors.too_many_attempts")
      redirect_to(passwordless_failure_redirect_path, status: :see_other, **redirect_to_options)
    rescue Errors::TokenAlreadyClaimedError
      flash.alert = I18n.t("passwordless.sessions.errors.token_claimed")
      redirect_to(passwordless_failure_redirect_path, status: :see_other, **redirect_to_options)
    rescue Errors::SessionTimedOutError
      flash.alert = I18n.t("passwordless.sessions.errors.session_expired")
      redirect_to(passwordless_failure_redirect_path, status: :see_other, **redirect_to_options)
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

    def call_or_return(value, *args)
      if value.respond_to?(:call)
        instance_exec(*args, &value)
      else
        value
      end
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
    end

    def normalized_email_param
      passwordless_session_params[email_field].to_s.downcase.strip
    end

    def handle_resource_not_found
      if Passwordless.config.paranoid
        redirect_to(
          Passwordless.context.path_for(
            authenticatable_class.model_name.to_s.tableize,
            id: SecureRandom.uuid,
            action: "show",
            **default_url_options
          ),
          flash: {notice: I18n.t("passwordless.sessions.create.email_sent")}
        )
      else
        raise(
          ActiveRecord::RecordNotFound,
          "Couldn't find #{authenticatable_type} with email #{normalized_email_param}"
        )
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
      @redirect_to_options ||= (Passwordless.config.redirect_to_response_options.dup || {})
    end

    def passwordless_session
      @passwordless_session ||= Session.find_by!(
        identifier: params[:id],
        authenticatable_type: authenticatable_type
      )
    end

    def find_passwordless_session_or_paranoid
      return passwordless_session unless Passwordless.config.paranoid

      @passwordless_session ||= Session.find_by(
        identifier: params[:id],
        authenticatable_type: authenticatable_type
      ) || Session.new(identifier: params[:id])
    end

    def passwordless_session_params
      params.require(:passwordless).permit(:token, authenticatable_class.passwordless_email_field)
    end
  end
end
